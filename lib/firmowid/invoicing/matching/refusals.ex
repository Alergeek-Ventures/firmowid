defmodule Firmowid.Invoicing.Matching.Refusals do
  @moduledoc """
  The pairs of an invoice and a transaction a person said do not belong together: they undid the
  link, or answered "not this invoice" to the inbox. Automatic matching does not link such a pair
  again and the inbox does not propose it; a person still can link it on the transaction's page.
  """

  alias Firmowid.Core
  alias Firmowid.Events
  alias Firmowid.Invoicing.CostInvoice

  defstruct undone: MapSet.new(), inbox_ids: MapSet.new()

  @type t :: %__MODULE__{
          undone: MapSet.t({invoice_id :: String.t(), transaction_id :: String.t()}),
          inbox_ids: MapSet.t(String.t())
        }

  @doc "Reads what people refused about the given invoices."
  @spec load([struct()], Ash.Scope.t()) :: t()
  def load([], _scope), do: %__MODULE__{}

  def load(invoices, scope) do
    undone =
      for {resource, invoices} <- Enum.group_by(invoices, & &1.__struct__),
          event <-
            Events.list_events!(
              %{
                record_ids: Enum.map(invoices, & &1.id),
                resource: resource,
                actions: [:disconnect_transactions, :disconnect_all_transactions]
              },
              scope: scope
            ),
          transaction_id <- transaction_ids(event),
          into: MapSet.new(),
          do: {event.record_id, transaction_id}

    # An item put aside only until a day comes back, so it is not refused.
    inbox_ids =
      for %{until: nil, item_id: id} <- Core.list_inbox_snoozes!(scope: scope),
          into: MapSet.new(),
          do: id

    %__MODULE__{undone: undone, inbox_ids: inbox_ids}
  end

  # Undoing every link of an invoice takes no arguments, so its metadata names the transactions.
  defp transaction_ids(%{action: :disconnect_all_transactions, metadata: metadata}),
    do: List.wrap(metadata["transaction_ids"])

  defp transaction_ids(%{data: data}), do: List.wrap(data["transaction_ids"])

  @doc "Whether a person refused this pair."
  @spec refused?(t(), struct(), struct()) :: boolean()
  def refused?(%__MODULE__{} = refusals, invoice, transaction) do
    MapSet.member?(refusals.undone, {invoice.id, transaction.id}) or
      MapSet.member?(refusals.inbox_ids, inbox_id(invoice, transaction)) or
      MapSet.member?(refusals.inbox_ids, overdue_inbox_id(invoice, transaction))
  end

  @doc "The id of the inbox item that proposes the pair."
  @spec inbox_id(struct(), struct()) :: String.t()
  def inbox_id(invoice, transaction), do: "match-#{invoice.id}-#{transaction.id}"

  @doc """
  The id of the inbox item that proposes the pair once the invoice is overdue. It is a stage of its
  own, which putting either the invoice or the earlier proposal aside until a day does not hide.
  """
  @spec overdue_inbox_id(struct(), struct()) :: String.t()
  def overdue_inbox_id(%CostInvoice{} = invoice, transaction), do: "overdue-cost-#{invoice.id}-#{transaction.id}"

  def overdue_inbox_id(invoice, transaction), do: "overdue-sales-#{invoice.id}-#{transaction.id}"
end
