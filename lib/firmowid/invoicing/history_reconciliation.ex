defmodule Firmowid.Invoicing.HistoryReconciliation do
  @moduledoc """
  Settles the invoices a KSeF history import brings in, which `Changes.ReconcileHistory` marks as
  awaiting it. They were paid or settled before Firmowid saw them, so each one is either linked to
  the bank transaction that paid it or skipped, never left among the unpaid invoices. An invoice the
  company linked or skipped meanwhile keeps that, and a partly paid one keeps waiting for the rest.

  The transactions the matching model scores for an invoice (`InvoiceMatching`) are its candidates,
  except those a person refused and those that paid another seller (`Matching.OtherSellers`). The
  best one automatic matching would link (`Matching.Certainty`) is linked. Without one the invoice
  is skipped, also when it has no candidates at all, as one from before the bank history or one paid
  through its correction (`InvoiceMatching.settled_through_correction/2`).

  The matching model on our server makes that choice alone: no invoice or transaction is sent to a
  language model, which the privacy policy promises about matching. Collective transfers are
  settled first, as in the hourly pass (`InvoiceMatching.settle_collective_payments/1`).
  """

  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.Certainty
  alias Firmowid.Invoicing.Matching.OtherSellers
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CollectivePayment

  require Ash.Query

  @doc """
  Settles up to `limit` of the organization's invoices awaiting reconciliation. Returns `:more` when
  others remain.
  """
  @spec reconcile(Ash.UUID.t(), pos_integer()) :: :done | :more
  def reconcile(organization_id, limit) do
    scope = InvoiceMatching.matcher_scope(organization_id)

    {collective, transactions} = InvoiceMatching.settle_collective_payments(scope)
    {invoices, rest} = scope |> awaiting_invoices(limit + 1) |> Enum.split(limit)

    # An invoice a waiting collective transfer names is not unpaid: a person decides about both.
    named =
      for transaction <- collective,
          {:ok, %{lines: lines}} <- [CollectivePayment.propose(transaction, scope)],
          line <- lines,
          into: MapSet.new(),
          do: line.invoice.id

    {waiting, invoices} = Enum.split_with(invoices, &(&1.id in named))
    Enum.each(waiting, &mark(&1, :keep, scope))

    _unmatched = Enum.reduce(invoices, transactions, &settle(&1, &2, scope))

    if rest == [], do: :done, else: :more
  end

  @doc "Whether any of the organization's invoices awaits reconciliation."
  @spec awaiting?(Firmowid.Scope.t()) :: boolean()
  def awaiting?(scope) do
    Enum.any?([CostInvoice, SalesInvoice], fn resource ->
      resource
      |> Ash.Query.filter(awaiting_history_reconciliation)
      |> Ash.exists?(scope: scope)
    end)
  end

  # The oldest `limit` of each kind: enough to fill a batch and to tell whether more remain.
  defp awaiting_invoices(scope, limit) do
    cost =
      Invoicing.list_cost_invoices!(%{},
        query: awaiting(CostInvoice, limit),
        load: [:original_invoice, :reconciliation_status, :effective_amount],
        scope: scope
      )

    sales =
      Invoicing.list_sales_invoices!(%{},
        query:
          SalesInvoice
          |> awaiting(limit)
          |> Ash.Query.filter(do: SalesInvoice.revenue_filter()),
        load: [
          :reconciliation_status,
          :effective_buyer_display_name_label,
          :effective_amount_due,
          :outstanding_amount
        ],
        scope: scope
      )

    # An invoice without a date comes last, as in the query.
    Enum.sort_by(cost ++ sales, fn %{issue_date: date, id: id} ->
      {is_nil(date), date && Date.to_gregorian_days(date), id}
    end)
  end

  defp awaiting(resource, limit) do
    resource
    |> Ash.Query.filter(awaiting_history_reconciliation)
    |> Ash.Query.sort(issue_date: :asc, id: :asc)
    |> Ash.Query.limit(limit)
  end

  # Returns the transactions still free for the next invoices. A cost correction is settled with
  # the invoice it corrects.
  defp settle(%CostInvoice{original_invoice: %CostInvoice{}} = correction, transactions, scope) do
    mark(correction, :keep, scope)
    transactions
  end

  defp settle(invoice, transactions, scope) do
    with false <- settled?(invoice),
         {transaction, score} <- certain_candidate(invoice, transactions, scope) do
      link(invoice, transaction, score, transactions, scope)
    else
      true ->
        mark(invoice, :keep, scope)
        transactions

      nil ->
        mark(invoice, :skip, scope)
        transactions
    end
  end

  # The best of the candidates sure enough to be linked without asking anyone, as in the hourly pass.
  # An invoice paid through its correction has none, as there.
  defp certain_candidate(invoice, transactions, scope) do
    candidate =
      invoice
      |> candidates(transactions, scope)
      |> Enum.find(fn {transaction, score} -> Certainty.certain?(invoice, transaction, score) end)

    if candidate && Enum.empty?(InvoiceMatching.settled_through_correction([invoice], scope)),
      do: candidate
  end

  defp settled?(invoice), do: invoice.reconciliation_status != :pending

  # A refund (a cost invoice with a positive amount, a sales one with a negative amount due) is not
  # paid by a transaction on the invoice's side.
  defp candidates(%CostInvoice{effective_amount: amount} = invoice, transactions, scope) do
    if Money.positive?(amount), do: [], else: score(invoice, transactions, scope)
  end

  defp candidates(%SalesInvoice{effective_amount_due: amount} = invoice, transactions, scope) do
    if Money.negative?(amount), do: [], else: score(invoice, transactions, scope)
  end

  defp score(invoice, transactions, scope) do
    refusals = Refusals.load([invoice], scope)
    other_sellers = OtherSellers.load([invoice], scope)

    invoice
    |> InvoiceMatching.score_and_sort_transactions(transactions)
    |> Enum.reject(fn {transaction, _score} ->
      Refusals.refused?(refusals, invoice, transaction) or
        OtherSellers.paid?(other_sellers, invoice, transaction)
    end)
  end

  # The company may have linked the invoice or the transaction meanwhile.
  defp link(invoice, transaction, score, transactions, scope) do
    others = List.delete(transactions, transaction)

    cond do
      invoice |> reload(scope) |> settled?() ->
        mark(invoice, :keep, scope)
        transactions

      Finances.list_transactions!(%{ids: [transaction.id], reconciliation: :pending},
        scope: scope
      ) == [] ->
        settle(invoice, others, scope)

      true ->
        connect(invoice, transaction, score, scope)
        mark(invoice, :keep, scope)
        others
    end
  end

  defp mark(invoice, :keep, scope), do: settle_history(invoice, false, scope)

  defp mark(invoice, :skip, scope), do: settle_history(invoice, unpaid?(reload(invoice, scope)), scope)

  # A partly paid invoice waits for the rest. Skipped, it would never ask for it.
  defp unpaid?(%SalesInvoice{outstanding_amount: left, effective_amount_due: due} = invoice),
    do: not settled?(invoice) and Money.equal?(left, due)

  defp unpaid?(%CostInvoice{} = invoice), do: not settled?(invoice)

  defp reload(%CostInvoice{id: id}, scope),
    do: Invoicing.get_cost_invoice!(id, load: [:reconciliation_status], scope: scope)

  defp reload(%SalesInvoice{id: id}, scope),
    do:
      Invoicing.get_sales_invoice!(id,
        load: [:reconciliation_status, :outstanding_amount, :effective_amount_due],
        scope: scope
      )

  defp connect(%CostInvoice{} = invoice, transaction, score, scope),
    do: Invoicing.connect_cost_invoice_transactions_auto_match!(invoice, [transaction.id], score, scope)

  defp connect(%SalesInvoice{} = invoice, transaction, score, scope),
    do: Invoicing.connect_sales_invoice_transactions_auto_match!(invoice, [transaction.id], score, scope)

  defp settle_history(%CostInvoice{} = invoice, skip, scope),
    do: Invoicing.settle_cost_invoice_history!(invoice, skip, scope: scope)

  defp settle_history(%SalesInvoice{} = invoice, skip, scope),
    do: Invoicing.settle_sales_invoice_history!(invoice, skip, scope: scope)
end
