defmodule Firmowid.Invoicing.Matching.Refusals do
  @moduledoc """
  The pairs of an invoice and a transaction a person said do not belong together: they undid the
  link, or answered "not this invoice" to the inbox. Automatic matching does not link such a pair
  again and the inbox does not propose it; a person still can link it on the transaction's page.

  `expected/1` tells the same of the pairs of an expected payment and a transaction.
  """

  alias Firmowid.Core
  alias Firmowid.Events
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Taxes.Forecast.LevyTransfers

  require Ash.Query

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
          # Undoing a batch of proposals leaves them to be answered again.
          event.metadata["source"] != "undone_proposal",
          transaction_id <- transaction_ids(event),
          into: MapSet.new(),
          do: {event.record_id, transaction_id}

    %__MODULE__{undone: undone, inbox_ids: put_aside_for_good(scope)}
  end

  @doc """
  What people refused about expected payments: they unlinked a transaction from one, or answered
  "not this payment" to the inbox.

  `item_ids` are the ids of the inbox items not to show: all those put aside for good, of whatever
  kind, and those that would propose an unlinked pair again (`LevyTransfers.match_id/2`), also for
  the row that replaced the expectation since: the forecast and an invoice issued again expect the
  same payment anew. `transaction_ids` are the transactions of the refused pairs, whichever
  expectation they were refused for.
  """
  @spec expected(Ash.Scope.t()) :: %{
          item_ids: MapSet.t(String.t()),
          transaction_ids: MapSet.t(String.t())
        }
  def expected(scope) do
    put_aside = put_aside_for_good(scope)

    events = Events.list_undone_fulfilments!(scope: scope)
    current = current_expectations(events, scope)

    undone =
      for event <- events,
          expected_id <- [event.record_id | for(e <- current, same_payment?(e, event), do: e.id)],
          transaction_id <- transaction_ids(event),
          do: {expected_id, transaction_id}

    answered =
      for "expected-match-" <> <<_expected_id::binary-size(36), "-", id::binary>> <- put_aside,
          do: id

    %{
      item_ids:
        MapSet.union(
          put_aside,
          MapSet.new(undone, fn {expected_id, id} ->
            LevyTransfers.match_id(expected_id, %Transaction{id: id})
          end)
        ),
      transaction_ids: MapSet.new(answered ++ Enum.map(undone, &elem(&1, 1)))
    }
  end

  # The expectations there are now of the payments the events tell about
  # (`ExpectedTransaction.Changes.RecordWhatWasExpected`).
  defp current_expectations(events, scope) do
    forecast_keys =
      for %{metadata: %{"forecast_key" => key}} when key != nil <- events, uniq: true, do: key

    invoice_ids =
      for %{metadata: %{"sales_invoice_ids" => ids}} <- events, id <- ids, uniq: true, do: id

    if forecast_keys == [] and invoice_ids == [] do
      []
    else
      Finances.list_expected_transactions!(%{},
        scope: scope,
        query:
          Ash.Query.filter(
            ExpectedTransaction,
            forecast_key in ^forecast_keys or exists(sales_invoices, id in ^invoice_ids)
          ),
        load: [:sales_invoices]
      )
    end
  end

  defp same_payment?(%{forecast_key: nil, sales_invoices: invoices}, %{metadata: metadata}),
    do: Enum.any?(invoices, &(&1.id in List.wrap(metadata["sales_invoice_ids"])))

  defp same_payment?(%{forecast_key: key}, %{metadata: metadata}), do: key == metadata["forecast_key"]

  # An item put aside only until a day comes back, so it is not refused.
  defp put_aside_for_good(scope) do
    for %{until: nil, item_id: id} <- Core.list_inbox_snoozes!(scope: scope),
        into: MapSet.new(),
        do: id
  end

  # Undoing every link of an invoice takes no arguments, so its metadata names the transactions.
  defp transaction_ids(%{action: :disconnect_all_transactions, metadata: metadata}),
    do: List.wrap(metadata["transaction_ids"])

  defp transaction_ids(%{data: data}), do: List.wrap(data["transaction_ids"])

  @doc "Whether a person refused this pair."
  @spec refused?(t(), struct(), struct()) :: boolean()
  def refused?(%__MODULE__{} = refusals, invoice, transaction) do
    undone?(refusals, invoice, transaction) or
      MapSet.member?(refusals.inbox_ids, inbox_id(invoice, transaction)) or
      MapSet.member?(refusals.inbox_ids, overdue_inbox_id(invoice, transaction))
  end

  @doc "Whether a person undid a link of this pair. The event log keeps it, so it cannot be taken back."
  @spec undone?(t(), struct(), struct()) :: boolean()
  def undone?(%__MODULE__{undone: undone}, invoice, transaction), do: MapSet.member?(undone, {invoice.id, transaction.id})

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
