defmodule Firmowid.Invoicing.Matching.History do
  @moduledoc """
  How a company's transfers came to have their invoices: which ones the automatic matching linked,
  which ones a person did, which ones still wait, and which automatic links a person undid.

  A transfer whose automatic link was undone counts as undone also when it now needs no invoice.
  Derived from the current links and the event log on every read; nothing is stored. An undo is
  the only sign of a wrong link, as nobody confirms the good ones.
  """

  alias Firmowid.Events
  alias Firmowid.Events.Event
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.RegressionPredictor
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Scope

  require Ash.Query

  @actions [:connect_transactions, :disconnect_transactions, :disconnect_all_transactions]
  @automatic ["auto_match", "history_reconciliation"]

  # How a transfer got its invoice. `:unknown` is a link the event log does not have, such as one
  # from before it was kept.
  @type origin :: :automatic | :manual | :unknown
  @type counts :: %{
          automatic: non_neg_integer(),
          manual: non_neg_integer(),
          unknown: non_neg_integer(),
          waiting: non_neg_integer(),
          undone: non_neg_integer()
        }
  @type undo :: %{
          transaction: Transaction.t(),
          invoice: CostInvoice.t() | SalesInvoice.t() | nil,
          undone_at: DateTime.t(),
          now: :same_again | :other | :waiting | :settled
        }

  @doc """
  The transfers booked since `from` that have an invoice or wait for one, counted by booking month
  (newest first), and the automatic links among them that a person undid (latest first).
  """
  @spec summary(Date.t(), Scope.t()) :: %{months: [{Date.t(), counts()}], undos: [undo()]}
  def summary(from, scope) do
    transactions =
      Finances.list_transactions!(%{date_from: from},
        load: [
          :direction,
          :counterparty_display_name,
          :reconciliation_status,
          cost_invoices: [],
          sales_invoices: []
        ],
        scope: scope
      )

    events = events_by_pair(scope)
    undos = undos(transactions, events, scope)
    undone = MapSet.new(undos, & &1.transaction.id)

    months =
      transactions
      |> Enum.map(&{Date.beginning_of_month(&1.booking_date), state(&1, events), &1.id})
      |> Enum.reject(fn {_month, state, id} -> is_nil(state) and not MapSet.member?(undone, id) end)
      |> Enum.group_by(&elem(&1, 0))
      |> Enum.map(fn {month, rows} -> {month, counts(rows, undone)} end)
      |> Enum.sort_by(&elem(&1, 0), {:desc, Date})

    %{months: months, undos: undos}
  end

  @doc "Adds the counts of several months up."
  @spec total([counts()]) :: counts()
  def total(counts) do
    Enum.reduce(counts, %{automatic: 0, manual: 0, unknown: 0, waiting: 0, undone: 0}, fn month, sum ->
      Map.merge(sum, month, fn _key, a, b -> a + b end)
    end)
  end

  defp counts(rows, undone) do
    states = Enum.frequencies_by(rows, &elem(&1, 1))

    %{
      automatic: Map.get(states, :automatic, 0),
      manual: Map.get(states, :manual, 0),
      unknown: Map.get(states, :unknown, 0),
      waiting: Map.get(states, :waiting, 0),
      undone: Enum.count(rows, &MapSet.member?(undone, elem(&1, 2)))
    }
  end

  # The events of each invoice and transfer, oldest first.
  defp events_by_pair(scope) do
    query =
      Event
      |> Ash.Query.filter(resource in [CostInvoice, SalesInvoice] and action in ^@actions)
      |> Ash.Query.sort(occurred_at: :asc, id: :asc)

    [query: query, scope: scope]
    |> Events.read_events!()
    |> Enum.flat_map(fn event -> for id <- transaction_ids(event), do: {{event.record_id, id}, event} end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # Salaries, business trips, skipped transfers and expected payments need no invoice.
  defp state(%Transaction{reconciliation_status: :pending}, _events), do: :waiting

  defp state(%Transaction{} = transaction, events) do
    case transaction.cost_invoices ++ transaction.sales_invoices do
      [] ->
        nil

      invoices ->
        origins = Enum.map(invoices, &origin(events[{&1.id, transaction.id}]))
        Enum.find([:manual, :unknown, :automatic], &(&1 in origins))
    end
  end

  defp origin(nil), do: :unknown

  defp origin(events) do
    case events |> Enum.filter(&(&1.action == :connect_transactions)) |> List.last() do
      nil -> :unknown
      event -> if automatic?(event), do: :automatic, else: :manual
    end
  end

  # A document uploaded on a transfer's page is linked from a lower score: a person chose that pair.
  defp automatic?(%{metadata: %{"source" => "auto_match", "confidence_score" => score}}) when is_number(score),
    do: RegressionPredictor.confident_match?(score)

  defp automatic?(%{metadata: metadata}), do: metadata["source"] in @automatic

  defp undos(transactions, events, scope) do
    by_id = Map.new(transactions, &{&1.id, &1})

    undone =
      for {{invoice_id, transaction_id}, pair_events} <- events,
          transaction = by_id[transaction_id],
          %{} = undo <- [last_undo(pair_events)],
          do: {invoice_id, transaction, undo}

    invoices = invoices(undone, scope)

    undone
    |> Enum.map(fn {invoice_id, transaction, undo} ->
      %{
        transaction: transaction,
        invoice: invoices[invoice_id],
        undone_at: undo.occurred_at,
        now: now(transaction, invoice_id)
      }
    end)
    |> Enum.sort_by(& &1.undone_at, {:desc, DateTime})
  end

  # The person's last undo of an automatic link, unless a person linked the same pair again.
  defp last_undo(events) do
    Enum.reduce(events, {nil, nil}, fn event, {link, undo} ->
      cond do
        event.action != :connect_transactions and link == :automatic -> {nil, event}
        event.action != :connect_transactions -> {nil, undo}
        automatic?(event) -> {:automatic, undo}
        true -> {:manual, nil}
      end
    end)
    |> elem(1)
  end

  defp now(transaction, invoice_id) do
    linked = Enum.map(transaction.cost_invoices ++ transaction.sales_invoices, & &1.id)

    cond do
      invoice_id in linked -> :same_again
      linked != [] -> :other
      transaction.reconciliation_status == :pending -> :waiting
      true -> :settled
    end
  end

  defp invoices([], _scope), do: %{}

  defp invoices(undone, scope) do
    ids = Enum.map(undone, &elem(&1, 0))

    cost = Invoicing.list_cost_invoices!(%{ids: ids}, load: [:effective_seller_display_name], scope: scope)

    sales =
      Invoicing.list_sales_invoices!(%{ids: ids}, load: [:effective_buyer_display_name_label], scope: scope)

    Map.new(cost ++ sales, &{&1.id, &1})
  end

  defp transaction_ids(%{action: :disconnect_all_transactions, metadata: metadata}),
    do: List.wrap(metadata["transaction_ids"])

  defp transaction_ids(%{data: data}), do: List.wrap(data["transaction_ids"])
end
