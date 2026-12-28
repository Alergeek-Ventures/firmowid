defmodule Firmowid.Invoicing.HistoryReconciliation do
  @moduledoc """
  Settles the invoices a KSeF history import brings in, which `Changes.ReconcileHistory` marks as
  awaiting it. They were paid or settled before Firmowid saw them, so each one is either linked to
  the bank transaction that paid it or skipped, never left among the unpaid invoices. An invoice the
  company linked or skipped meanwhile keeps that, and a partly paid one keeps waiting for the rest.

  An invoice is linked to the transaction the hourly pass would link it to
  (`InvoiceMatching.unrivalled_pairs_of/4`). When another pair is just as certain, the invoice stays
  pending and a person decides. It also stays pending when its certain transaction was settled or
  changed meanwhile. Without a certain transaction it is skipped, as one from before the bank history
  or one paid through its correction.

  The matching model on our server makes that choice alone: no invoice or transaction is sent to a
  language model, which the privacy policy promises about matching. Collective transfers are
  settled first, as in the hourly pass (`InvoiceMatching.settle_collective_payments/1`).
  """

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

    {collective, transactions, failures} = InvoiceMatching.settle_collective_payments(scope)
    {invoices, rest} = scope |> awaiting_invoices(limit + 1) |> Enum.split(limit)

    {named, proposal_failures} = invoices_of_collective_payments(collective, scope)
    {waiting, invoices} = Enum.split_with(invoices, &(InvoiceMatching.invoice_key(&1) in named))
    Enum.each(waiting, &mark(&1, :keep, scope))

    {pairs, contested, pair_failures} =
      InvoiceMatching.unrivalled_pairs_of(invoices, transactions, named, scope)

    failed = MapSet.new(pair_failures, fn {key, _error} -> key end)

    pairs =
      Map.new(pairs, fn {invoice, _transaction, _score} = pair ->
        {InvoiceMatching.invoice_key(invoice), pair}
      end)

    for invoice <- invoices,
        InvoiceMatching.invoice_key(invoice) not in failed,
        do: settle(invoice, pairs, contested, scope)

    case InvoiceMatching.pass_result(failures ++ proposal_failures ++ pair_failures) do
      :ok -> if rest == [], do: :done, else: :more
      {:error, error} -> raise error
    end
  end

  # An invoice a waiting collective transfer names is not unpaid: a person decides about both.
  defp invoices_of_collective_payments(collective, scope) do
    results =
      for transaction <- collective,
          do:
            InvoiceMatching.attempt([transaction], fn ->
              {:ok, CollectivePayment.propose(transaction, scope)}
            end)

    named =
      for {:ok, {:ok, %{lines: lines}}} <- results,
          line <- lines,
          into: MapSet.new(),
          do: InvoiceMatching.invoice_key(line.invoice)

    {named, for({:error, failure} <- results, do: failure)}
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
      pair = pairs[key] -> link(pair, scope)
      # From now on an ordinary pending invoice, which a person decides about.
      key in contested -> mark(invoice, :keep, scope)
      true -> mark(invoice, :skip, scope)
    end
  end

  defp settled?(invoice), do: invoice.reconciliation_status != :pending

  # When the pair is not linked, someone settled or changed one of its sides meanwhile. The invoice is
  # then not skipped, which would be final: while it is unpaid, the hourly pass judges it again.
  defp link({invoice, transaction, score}, scope) do
    match = %{confidence_score: score, source: :auto_match}

    case InvoiceMatching.link_unsettled(transaction, [invoice], match, scope) do
      {:ok, _result} -> mark(invoice, :keep, scope)
      {:error, error} -> raise error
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

  defp settle_history(%CostInvoice{} = invoice, skip, scope),
    do: Invoicing.settle_cost_invoice_history!(invoice, skip, scope: scope)

  defp settle_history(%SalesInvoice{} = invoice, skip, scope),
    do: Invoicing.settle_sales_invoice_history!(invoice, skip, scope: scope)
end
