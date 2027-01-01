defmodule Firmowid.Billing.StripeEvents do
  @moduledoc """
  Applies the Stripe events Firmowid listens to (as string-keyed maps).

  Every event about a subscription (`customer.subscription.created|updated|deleted`, which also
  cover a completed Checkout) reads the Stripe subscription again and makes the organization's
  plan follow its current state (`Organization :follow_stripe_subscription`), so a repeated or
  late event changes nothing. Two events can be applied at once, and the slower one can hold a
  state Stripe has left since, so `sync/1` starts again when the organization changed before it
  saved, or the subscription after that. The organization comes from the metadata of the subscription, or
  of its customer, so a subscription a superuser creates in the Stripe Dashboard is followed like
  one bought in Checkout; an organization this environment does not know (another environment
  sharing the Stripe account) is ignored.

  Firmowid's own payments are invoiced by the seller organization's own Stripe integration
  (`Firmowid.Invoicing.StripeConnection`), not here: the plan follows the subscription events.
  A trialing subscription also schedules the reminder that its trial ends
  (`Firmowid.Billing.Workers.TrialEndingWorker`), and a failed payment of a subscription's
  invoice (`invoice.payment_failed`) the email about it (`Firmowid.Billing.Workers.PaymentFailedWorker`).
  Stripe's own customer emails are switched off in the Stripe Dashboard: these replace them, and
  the invoices come from that integration.
  """

  alias Ash.Error.Changes.StaleRecord
  alias Ash.Error.Invalid
  alias Firmowid.Billing
  alias Firmowid.Billing.StripeTerms
  alias Firmowid.Billing.Workers.PaymentFailedWorker
  alias Firmowid.Billing.Workers.TrialEndingWorker
  alias Firmowid.Core

  @subscription_events ~w(customer.subscription.created customer.subscription.updated customer.subscription.deleted)

  @doc "The event types a webhook endpoint of Firmowid listens to."
  @spec types() :: [String.t()]
  def types, do: ["invoice.payment_failed" | @subscription_events]

  @doc "Applies a verified Stripe event."
  @spec handle(map()) :: :ok | {:error, term()}
  def handle(%{"type" => type, "data" => %{"object" => object}}) do
    case {type, object} do
      {type, %{"id" => stripe_id}} when type in @subscription_events ->
        ok(sync(stripe_id))

      {"invoice.payment_failed", %{"id" => invoice_id}} ->
        ok(report_failed_payment(invoice_id))

      _other ->
        :ok
    end
  end

  @doc """
  Makes the organization named in the metadata of the Stripe subscription's customer follow
  it, as Stripe reports it now. Returns the organization, or `:foreign` when this environment does not know it.
  """
  @spec sync(String.t()) :: {:ok, Firmowid.Core.Organization.t() | :foreign} | {:error, term()}
  def sync(stripe_id) do
    with {:ok, stripe} <- subscription(stripe_id), do: follow(organization_id(stripe), stripe_id)
  end

  # Whoever saves last reads Stripe after every other save, so the plan ends as Stripe has it.
  # A lock instead would have to be held, with its database connection, through the calls to Stripe.
  defp follow(organization_id, stripe_id) do
    # The organization is read before Stripe: a change made since then may be newer than the answer,
    # and saving refuses it as stale. `{:ok, :foreign}` does not match and is returned as it is.
    with {:ok, %{id: _id} = organization} <- organization(organization_id),
         {:ok, stripe} <- subscription(stripe_id),
         {:ok, organization} <-
           Core.follow_organization_stripe_subscription(
             organization,
             stripe,
             scope: Billing.scope(organization.id)
           ),
         {:ok, current} <- subscription(stripe_id) do
      if followed(current) == followed(stripe) do
        with {:ok, _job} <- remind_of_trial_end(organization.id, current), do: {:ok, organization}
      else
        follow(organization_id, stripe_id)
      end
    else
      {:error, %Invalid{errors: [%StaleRecord{}]}} -> follow(organization_id, stripe_id)
      other -> other
    end
  end

  defp subscription(stripe_id), do: StripeTerms.request(:get, "/v1/subscriptions/#{stripe_id}", %{expand: ["customer"]})

  # What the organization takes from a subscription (`Firmowid.Core.Changes.FollowStripeSubscription`).
  defp followed(%{"status" => status, "customer" => customer, "items" => %{"data" => items}}),
    do: {status, customer["id"], customer["deleted"], Enum.map(items, & &1["price"]["lookup_key"])}

  defp remind_of_trial_end(organization_id, %{"status" => "trialing"} = stripe),
    do: TrialEndingWorker.schedule(organization_id, stripe)

  defp remind_of_trial_end(_organization_id, _stripe), do: {:ok, nil}

  # Only a subscription's invoice is about a plan; Stripe's own email covered no other either.
  defp report_failed_payment(invoice_id) do
    with {:ok, invoice} <-
           StripeTerms.request(:get, "/v1/invoices/#{invoice_id}", %{
             expand: ["customer"]
           }) do
      case invoice["parent"] do
        %{"subscription_details" => %{"metadata" => metadata}} ->
          # `{:ok, :foreign}` does not match and is returned as it is.
          with {:ok, %{id: organization_id}} <-
                 organization(
                   metadata["organization_id"] ||
                     invoice["customer"]["metadata"]["organization_id"]
                 ) do
            PaymentFailedWorker.schedule(organization_id, invoice)
          end

        _other ->
          {:ok, nil}
      end
    end
  end

  # A subscription bought in Checkout names its organization itself, which a customer deleted at
  # Stripe no longer does; one created in the Stripe Dashboard is found through its customer.
  defp organization_id(stripe) do
    stripe["metadata"]["organization_id"] || stripe["customer"]["metadata"]["organization_id"]
  end

  defp organization(nil), do: {:ok, :foreign}

  defp organization(org_id) do
    case Core.get_organization(org_id, scope: Billing.scope(org_id), not_found_error?: false) do
      {:ok, nil} -> {:ok, :foreign}
      {:ok, organization} -> {:ok, organization}
      {:error, error} -> {:error, error}
    end
  end

  defp ok({:ok, _result}), do: :ok
  defp ok({:error, error}), do: {:error, error}
end
