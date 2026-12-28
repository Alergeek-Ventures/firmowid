defmodule Firmowid.Invoicing.SalesInvoice.Dispatchers.Email do
  @moduledoc """
  Dispatches sales invoice communication events to the email channel.

  An invoice goes to its buyer when `should_send_emails` is set and to each third party with
  `send_email`, every recipient in a delivery of its own. Reminders go to the same recipients, each
  on its own cadence and stopped after its own last delivery failed.
  """

  import Firmowid.Invoicing.SalesInvoice, only: [is_correction_kind: 1]

  alias Firmowid.ErrorKind
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Scope

  require Logger

  @reminder_cadence_days 7

  @doc """
  Dispatches a sales invoice event to the email channel.
  """
  @spec dispatch(
          SalesInvoice.t(),
          :issued_offline | :issued_outside_ksef | :ksef_confirmed | :overdue_reminder,
          Scope.t()
        ) ::
          {:ok, :dispatched | :skipped} | {:error, term()}
  # An invoice issued in offline24 mode went out when it was issued.
  def dispatch(%SalesInvoice{ksef_offline_xml: xml}, :ksef_confirmed, _scope) when is_binary(xml), do: {:ok, :skipped}

  def dispatch(%SalesInvoice{} = invoice, event, scope) do
    invoice = Ash.load!(invoice, [:third_parties, :email_deliveries], scope: scope)

    case recipients(invoice) do
      [] -> {:ok, :skipped}
      recipients -> dispatch_to(invoice, event, recipients, scope)
    end
  end

  @doc """
  Queues the e-mail with the invoice to its buyer because a user asked for it, also when
  `should_send_emails` is off or it was sent before.
  """
  @spec send_document(SalesInvoice.t(), Scope.t()) :: {:ok, :dispatched} | {:error, term()}
  def send_document(%SalesInvoice{} = invoice, scope),
    do: enqueue(invoice, document_delivery_type(invoice), [nil], scope, "requested invoice")

  @doc """
  Queues a payment reminder to its buyer because a user asked for it, also when
  `should_send_emails` is off.
  """
  @spec send_reminder(SalesInvoice.t(), Scope.t()) :: {:ok, :dispatched} | {:error, term()}
  def send_reminder(%SalesInvoice{} = invoice, scope),
    do: enqueue(invoice, :reminder, [nil], scope, "requested payment reminder")

  # The buyer is nil; a third party is its ID.
  defp recipients(invoice) do
    buyer = if invoice.should_send_emails, do: [nil], else: []
    buyer ++ for(%{send_email: true, id: id} <- invoice.third_parties, do: id)
  end

  defp dispatch_to(invoice, event, recipients, scope)
       when event in [:issued_offline, :issued_outside_ksef, :ksef_confirmed] do
    enqueue(invoice, document_delivery_type(invoice), recipients, scope, "issued invoice")
  end

  defp dispatch_to(invoice, :overdue_reminder, recipients, scope) do
    case Enum.filter(recipients, &should_dispatch_reminder?(invoice, &1)) do
      [] -> {:ok, :skipped}
      due -> enqueue(invoice, :reminder, due, scope, "overdue reminder")
    end
  end

  defp enqueue(invoice, delivery_type, recipients, scope, event) do
    Enum.reduce_while(recipients, {:ok, :dispatched}, fn third_party_id, result ->
      invoice.id
      |> Invoicing.enqueue_sales_invoice_email(delivery_type, %{third_party_id: third_party_id}, scope: scope)
      |> normalize_dispatch_result(invoice, scope, event)
      |> case do
        {:ok, :dispatched} -> {:cont, result}
        error -> {:halt, error}
      end
    end)
  end

  defp should_dispatch_reminder?(invoice, recipient) do
    deliveries =
      Enum.filter(invoice.email_deliveries, &(&1.sales_invoice_third_party_id == recipient))

    not last_email_delivery_failed?(deliveries) and reminder_cadence_elapsed?(deliveries)
  end

  defp normalize_dispatch_result({:ok, :enqueued}, _invoice, _scope, _event), do: {:ok, :dispatched}

  defp normalize_dispatch_result({:error, reason}, invoice, scope, event) do
    Logger.error(
      "Failed to dispatch #{event} email invoice_id=#{invoice.id} org=#{scope.tenant} reason=#{ErrorKind.classify(reason)}"
    )

    {:error, reason}
  end

  defp reminder_cadence_elapsed?(deliveries) do
    case last_sent_reminder_at(deliveries) do
      nil ->
        true

      %DateTime{} = sent_at ->
        Date.diff(Date.utc_today(), DateTime.to_date(sent_at)) >= @reminder_cadence_days
    end
  end

  defp last_email_delivery_failed?(deliveries) do
    case last_email_delivery(deliveries) do
      %{status: :failed} -> true
      _delivery -> false
    end
  end

  defp last_email_delivery(deliveries) do
    deliveries
    |> Enum.map(fn delivery -> {delivery, delivery_occurred_at(delivery)} end)
    |> Enum.reject(fn {_delivery, occurred_at} -> is_nil(occurred_at) end)
    |> Enum.max_by(fn {_delivery, occurred_at} -> occurred_at end, DateTime, fn -> nil end)
    |> case do
      nil -> nil
      {delivery, _occurred_at} -> delivery
    end
  end

  defp delivery_occurred_at(%{status: :sent, sent_at: sent_at, inserted_at: inserted_at}) do
    to_datetime(sent_at || inserted_at)
  end

  defp delivery_occurred_at(%{status: :failed, failed_at: failed_at, inserted_at: inserted_at}) do
    to_datetime(failed_at || inserted_at)
  end

  defp last_sent_reminder_at(deliveries) do
    deliveries
    |> Enum.filter(&(&1.delivery_type == :reminder and &1.status == :sent))
    |> Enum.map(&to_datetime(&1.sent_at || &1.inserted_at))
    |> Enum.reject(&is_nil/1)
    |> Enum.max(DateTime, fn -> nil end)
  end

  defp document_delivery_type(%SalesInvoice{ksef_invoice_kind: kind}) when is_correction_kind(kind),
    do: :invoice_correction

  defp document_delivery_type(%SalesInvoice{}), do: :basic

  defp to_datetime(nil), do: nil
  defp to_datetime(%DateTime{} = value), do: value
  defp to_datetime(%NaiveDateTime{} = value), do: DateTime.from_naive!(value, "Etc/UTC")
end
