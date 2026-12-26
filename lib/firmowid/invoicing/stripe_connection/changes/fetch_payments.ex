defmodule Firmowid.Invoicing.StripeConnection.Changes.FetchPayments do
  @moduledoc """
  Records the payments and refunds Stripe reported since the connection's last check and moves
  the check on.

  Stripe's `payment_intent.succeeded` and `charge.refunded` events since `events_since` are
  read, every page, before the transaction. Each payment is recorded (`StripePayment :record`,
  which issues its invoice), then each succeeded refund of a charge whose payment is recorded
  (`StripeRefund :record`, which corrects the invoice); a refund of a payment from before the
  connection is not the integration's. The next check starts at the newest event read, not at
  the time of this one, so an event Stripe lists a moment late is still read. The newest event is
  therefore read again by every check; a payment or refund already settled is left out, because
  recording it again would queue its job again. A pending one is not: a refund still waiting for
  KSeF has to be corrected before a newer one of the same payment. A failed check moves nothing,
  so the next one reads the same events again.
  """

  use Ash.Resource.Change

  alias Firmowid.Billing.StripeTerms
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.StripeConnection.Access
  alias Firmowid.Invoicing.StripePayment
  alias Firmowid.Invoicing.StripeRefund
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_transaction(changeset, fn %{data: connection} = changeset ->
      scope =
        Scope.new!(
          %SystemActor{org_id: connection.organization_id, role: :stripe_invoicing},
          connection.organization_id
        )

      with {:ok, api_key} <- Access.api_key(connection),
           connection = %{connection | api_key: api_key},
           {:ok, events} <- events(connection),
           :ok <- record_payments(events, scope),
           :ok <- record_refunds(events, connection, scope) do
        Ash.Changeset.force_change_attribute(
          changeset,
          :events_since,
          events_since(events, connection)
        )
      else
        # Stripe says what went wrong in its message; the company reads it in the history.
        {:error, %Stripe.Error{message: message}} -> Ash.Changeset.add_error(changeset, message)
        {:error, error} -> Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  defp events(connection) do
    StripeTerms.list(request(connection), "/v1/events", %{
      types: ["payment_intent.succeeded", "charge.refunded"],
      created: %{gte: DateTime.to_unix(connection.events_since)}
    })
  end

  defp record_payments(events, scope) do
    events = Enum.filter(events, &(&1["type"] == "payment_intent.succeeded"))
    ids = Enum.map(events, & &1["data"]["object"]["id"])

    with {:ok, recorded} <- recorded(StripePayment, :payment_intent_id, ids, scope) do
      events
      |> Enum.reject(&settled?(recorded, &1["data"]["object"]["id"]))
      |> each(fn %{"created" => created, "data" => %{"object" => payment}} ->
        Invoicing.record_stripe_payment(
          %{
            payment_intent_id: payment["id"],
            paid_at: DateTime.from_unix!(created),
            amount: StripeTerms.amount(payment["amount_received"], payment["currency"]),
            currency: String.upcase(payment["currency"])
          },
          scope: scope
        )
      end)
    end
  end

  # A charge's event lists no refunds, so they are read from Stripe.
  defp record_refunds(events, connection, scope) do
    charges =
      for %{"type" => "charge.refunded", "data" => %{"object" => charge}} <- events,
          uniq: true,
          do: {charge["id"], charge["payment_intent"]}

    with {:ok, recorded} <-
           recorded(StripePayment, :payment_intent_id, Enum.map(charges, &elem(&1, 1)), scope) do
      charges
      |> Enum.filter(fn {_charge_id, payment_intent_id} ->
        is_map_key(recorded, payment_intent_id)
      end)
      |> each(fn {charge_id, _payment_intent_id} ->
        record_charge_refunds(charge_id, connection, scope)
      end)
    end
  end

  # The statuses of the recorded payments or refunds with these Stripe ids, by that id (`key`).
  defp recorded(_resource, _key, [], _scope), do: {:ok, %{}}

  defp recorded(resource, key, stripe_ids, scope) do
    resource
    |> Ash.Query.filter(^ref(key) in ^stripe_ids)
    |> Ash.Query.select([key, :status])
    |> Ash.read(scope: scope)
    |> case do
      {:ok, records} -> {:ok, Map.new(records, &{Map.fetch!(&1, key), &1.status})}
      {:error, error} -> {:error, error}
    end
  end

  defp settled?(recorded, stripe_id), do: Map.get(recorded, stripe_id, :pending) != :pending

  defp record_charge_refunds(charge_id, connection, scope) do
    with {:ok, refunds} <-
           StripeTerms.list(request(connection), "/v1/refunds", %{charge: charge_id}),
         {:ok, recorded} <-
           recorded(StripeRefund, :refund_id, Enum.map(refunds, & &1["id"]), scope) do
      # Oldest first, so each correction follows the ones before it.
      refunds
      |> Enum.filter(&(&1["status"] == "succeeded" and not settled?(recorded, &1["id"])))
      |> Enum.reverse()
      |> each(fn refund ->
        Invoicing.record_stripe_refund(
          %{
            refund_id: refund["id"],
            payment_intent_id: refund["payment_intent"],
            refunded_at: DateTime.from_unix!(refund["created"]),
            amount: StripeTerms.amount(refund["amount"], refund["currency"]),
            currency: String.upcase(refund["currency"])
          },
          scope: scope
        )
      end)
    end
  end

  defp each(items, fun) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case fun.(item) do
        {:ok, _recorded} -> {:cont, :ok}
        :ok -> {:cont, :ok}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp request(connection), do: &StripeTerms.request(:get, &1, &2, api_key: connection.api_key)

  defp events_since([], connection), do: connection.events_since

  defp events_since(events, _connection), do: events |> Enum.map(& &1["created"]) |> Enum.max() |> DateTime.from_unix!()
end
