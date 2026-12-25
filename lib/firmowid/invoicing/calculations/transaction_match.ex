defmodule Firmowid.Invoicing.Calculations.TransactionMatch do
  @moduledoc """
  How an invoice came to be connected to a transaction: `%{source: source, confidence_score: score}`,
  or nil when the event log has no record of that connection.

  `source` is `:auto_match` (with the model's score), `:manual`, `:history_reconciliation` or
  `:collective_identifier` (the title of the transfer named the invoice).
  The connection is the latest event that connects the transaction to the invoice, unless a
  later event disconnects it again. One query reads the events of all the invoices.
  """
  use Ash.Resource.Calculation

  alias Firmowid.Events
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Scope

  @actions [:connect_transactions, :disconnect_transactions, :disconnect_all_transactions]

  @impl true
  def calculate([], _opts, _context), do: []

  def calculate([%resource{} | _rest] = invoices, _opts, context) do
    transaction_id = context.arguments.transaction_id

    events =
      %{record_ids: Enum.map(invoices, & &1.id), resource: resource, actions: @actions}
      |> Events.list_events!(Ash.Context.to_opts(context))
      |> Enum.group_by(& &1.record_id)

    Enum.map(invoices, fn invoice ->
      events |> Map.get(invoice.id, []) |> match(transaction_id)
    end)
  end

  @doc "Whether any of the sales invoices was once connected to the transaction and then taken off it."
  @spec undone?([Ash.UUID.t()], Ash.UUID.t(), Scope.t()) :: boolean()
  def undone?(sales_invoice_ids, transaction_id, scope) do
    %{
      record_ids: sales_invoice_ids,
      resource: SalesInvoice,
      actions: [:disconnect_transactions, :disconnect_all_transactions]
    }
    |> Events.list_events!(scope: scope)
    |> Enum.any?(&concerns?(&1, transaction_id))
  end

  # Newest first: the first event that concerns the transaction decides.
  defp match(events, transaction_id) do
    events
    |> Enum.find_value(fn event ->
      cond do
        not concerns?(event, transaction_id) -> nil
        event.action == :connect_transactions -> {:match, source_of(event.metadata)}
        true -> :disconnected
      end
    end)
    |> case do
      {:match, match} -> match
      _disconnected_or_none -> nil
    end
  end

  defp concerns?(%{action: :disconnect_all_transactions, metadata: metadata}, transaction_id),
    do: transaction_id in List.wrap(metadata["transaction_ids"])

  defp concerns?(%{data: data}, transaction_id), do: transaction_id in List.wrap(data["transaction_ids"])

  # An event of a source we do not know tells nothing: no label.
  defp source_of(metadata) do
    case metadata["source"] do
      "auto_match" -> %{source: :auto_match, confidence_score: metadata["confidence_score"]}
      "history_reconciliation" -> %{source: :history_reconciliation, confidence_score: nil}
      "collective_identifier" -> %{source: :collective_identifier, confidence_score: nil}
      "manual" -> %{source: :manual, confidence_score: nil}
      _unknown_or_missing -> nil
    end
  end
end
