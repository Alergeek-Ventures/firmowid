defmodule Firmowid.Invoicing.HistoryReconciliation do
  @moduledoc """
  Settles the invoices a KSeF history import brings in, which `Changes.ReconcileHistory` marks as
  awaiting it. They were paid or settled before Firmowid saw them, so each one is either linked to
  the bank transaction that paid it or skipped, never left among the unpaid invoices. An invoice the
  company linked or skipped meanwhile keeps that, and a partly paid one keeps waiting for the rest.

  An invoice is linked to the transaction the hourly pass would link it to
  (`InvoiceMatching.unrivalled_pairs_of/4`). When another pair is just as certain, the invoice stays
  pending and a person decides. Without a certain transaction it is skipped, as one from before the
  bank history or one paid through its correction.

  The matching model on our server makes that choice alone: no invoice or transaction is sent to a
  language model, which the privacy policy promises about matching. Collective transfers are
  settled first, as in the hourly pass (`InvoiceMatching.settle_collective_payments/1`).
  """

  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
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
          do: InvoiceMatching.invoice_key(line.invoice)

    {waiting, invoices} = Enum.split_with(invoices, &(InvoiceMatching.invoice_key(&1) in named))
    Enum.each(waiting, &mark(&1, :keep, scope))

    {pairs, contested} = InvoiceMatching.unrivalled_pairs_of(invoices, transactions, named, scope)

    pairs =
      Map.new(pairs, fn {invoice, transaction, score} ->
        {InvoiceMatching.invoice_key(invoice), {transaction, score}}
      end)

    Enum.each(invoices, &settle(&1, pairs, contested, scope))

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

  # A cost correction is settled with the invoice it corrects.
  defp settle(%CostInvoice{original_invoice: %CostInvoice{}} = correction, _pairs, _contested, scope),
    do: mark(correction, :keep, scope)

  defp settle(invoice, pairs, contested, scope) do
    key = InvoiceMatching.invoice_key(invoice)

    cond do
      settled?(invoice) -> mark(invoice, :keep, scope)
      pair = pairs[key] -> link(invoice, pair, scope)
      # From now on an ordinary pending invoice, which a person decides about.
      key in contested -> mark(invoice, :keep, scope)
      true -> mark(invoice, :skip, scope)
    end
  end

  defp settled?(invoice), do: invoice.reconciliation_status != :pending

  # The company may have linked the invoice or the transaction meanwhile. No other transaction is
  # certain for the invoice.
  defp link(invoice, {transaction, score}, scope) do
    cond do
      invoice |> reload(scope) |> settled?() ->
        mark(invoice, :keep, scope)

      Finances.list_transactions!(%{ids: [transaction.id], reconciliation: :pending},
        scope: scope
      ) == [] ->
        mark(invoice, :skip, scope)

      true ->
        connect(invoice, transaction, score, scope)
        mark(invoice, :keep, scope)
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
