defmodule Mix.Tasks.Reconciliation.Evaluate.Proposals do
  @moduledoc """
  Asks the application what it proposes for an invoice and the transaction that really paid it, in the
  state the database is in now:

    * the transactions listed on the invoice's page (`InvoiceMatching.get_potential_transactions_for_invoice/2`),
    * the invoices listed on the transaction's page (`InvoiceMatching.get_potential_invoices_for_transaction/2`),
    * the pairs the inbox recommends (`InvoiceMatching.recommendations/3` with the inbox's minimum score).

  A partner missing from a list gets the first condition of the matching code that keeps it out. Dates and
  amounts are not compared here: `Matching.Windowing` is asked again. When several conditions hold, only the
  first of `missing/2` is named, though the application may check them in another order.

  The inbox shows less than it recommends: an item put aside until a day is hidden by its page, not by
  `recommendations/3`.
  """

  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.Windowing
  alias Firmowid.Invoicing.RecommendationThresholds
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Scope
  alias Mix.Tasks.Reconciliation.Evaluate.History

  require Ash.Query

  @type place :: pos_integer() | condition()
  @type condition ::
          :refund
          | :transaction_not_pending
          | :invoice_not_pending
          | :no_date
          | :outside_dates
          | :direction
          | :amount
          | :not_payable
          | :settled_by_original
          | :unexplained
  @type proposal :: %{transactions: place(), invoices: place(), inbox: :this | :another | :none}

  # What the pages load for matching (`transaction_suggestions` of both resources).
  @invoices %{
    cost: {CostInvoice, [:effective_amount, :transactions, :reconciliation_status]},
    sales:
      {SalesInvoice,
       [
         :effective_amount_due,
         :effective_buyer_display_name_label,
         :transactions,
         :reconciliation_status
       ]}
  }

  @doc "The pairs the inbox recommends now."
  @spec recommended(Scope.t()) :: [History.pair()]
  def recommended(scope) do
    recommendations =
      scope
      |> InvoiceMatching.list_pending_transactions([:bank_account])
      |> InvoiceMatching.recommendations(scope, RecommendationThresholds.high_threshold())

    for {invoice, transaction, _score} <- recommendations, do: {invoice.id, transaction.id}
  end

  @doc "Where the invoice and the transaction of a pair stand in each other's list and in the inbox."
  @spec look(:cost | :sales, History.pair(), [History.pair()], Scope.t()) :: proposal()
  def look(side, {invoice_id, transaction_id} = pair, recommended, scope) do
    {resource, load} = @invoices[side]
    invoice = Ash.get!(resource, invoice_id, load: load, scope: scope)

    transaction =
      Finances.get_transaction!(transaction_id, load: [:reconciliation_status], scope: scope)

    transactions = InvoiceMatching.get_potential_transactions_for_invoice(invoice, scope)
    invoices = InvoiceMatching.get_potential_invoices_for_transaction(transaction, scope)

    inbox =
      cond do
        pair in recommended ->
          :this

        Enum.any?(recommended, fn {i, t} -> i == invoice_id or t == transaction_id end) ->
          :another

        true ->
          :none
      end

    %{
      transactions: rank(transactions, transaction_id) || missing(invoice, transaction),
      invoices: rank(invoices, invoice_id) || missing_invoice(invoice, transaction, scope),
      inbox: inbox
    }
  end

  defp rank(candidates, id) do
    index = Enum.find_index(candidates, fn {candidate, _score} -> candidate.id == id end)
    index && index + 1
  end

  defp missing_invoice(%{reconciliation_status: status}, %{reconciliation_status: :pending}, _scope)
       when status != :pending, do: :invoice_not_pending

  defp missing_invoice(invoice, transaction, scope) do
    with :unexplained <- missing(invoice, transaction), do: left_out(invoice, scope)
  end

  # Only a transaction's list and the inbox leave these out; the invoice's own list does not ask.
  defp left_out(%SalesInvoice{id: id}, scope) do
    query = Ash.Query.filter(SalesInvoice, do: SalesInvoice.payable_filter())

    found =
      Invoicing.list_sales_invoices!(%{ids: [id], submission: :confirmed},
        query: query,
        scope: scope
      )

    if found == [], do: :not_payable, else: :unexplained
  end

  defp left_out(%CostInvoice{id: id}, scope) do
    found = Invoicing.list_cost_invoices!(%{ids: [id], merge_corrections: true}, scope: scope)
    if found == [], do: :settled_by_original, else: :unexplained
  end

  defp missing(invoice, transaction) do
    window = Windowing.date_window(invoice)

    cond do
      refund?(invoice) ->
        :refund

      transaction.reconciliation_status != :pending ->
        :transaction_not_pending

      window == nil ->
        :no_date

      not within?(transaction.booking_date, window) ->
        :outside_dates

      candidate?(invoice, transaction) ->
        :unexplained

      candidate?(invoice, %{transaction | amount: Money.negate!(transaction.amount)}) ->
        :direction

      true ->
        :amount
    end
  end

  defp refund?(%CostInvoice{effective_amount: amount}), do: Money.positive?(amount)
  defp refund?(%SalesInvoice{}), do: false

  defp within?(date, {from, to}), do: Date.compare(date, from) != :lt and Date.compare(date, to) != :gt

  defp candidate?(invoice, transaction), do: Windowing.pre_filter_invoice_transactions(invoice, [transaction]) != []
end
