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

  It also asks why the matching pass that has just run on this state did not link the pair
  (`InvoiceMatching.judge_pair/4`), and tells it in `kept_by`:

    * the reason of the first rule of the pass that leaves the pair for a person, in the pass's own word;
    * `rival`, the last of those reasons: every rule lets the pair through, but another pair of the invoice
      or of the transaction is just as certain, or an invoice the pass fails on might be the one the
      transaction pays, so the pass links nothing;
    * `failed`: the pass fails on the pair, for example because a currency has no exchange rate;
    * `not_a_candidate:` and the condition above, when the pass does not even score the pair;
    * `taken_earlier`: the pass itself gave the invoice or the transaction to another in an earlier hour;
    * `outranked`: every rule lets the pair through and it has no rival, but the pass linked one of the two
      to another now, as when a collective transfer pays the invoice first;
    * `nothing`: every rule lets the pair through and the pass linked neither.

  The pass ran on the very state that is explained, with both records there, so `nothing` is not a matter
  of time: it means the pass has a rule that `judge_pair/4` does not know, and should not occur.

  For a pair of an invoice with several transfers in history, or of a transfer with several invoices, it
  also asks what kept the pass from linking the whole group, seen from the invoice and from the transfer
  (`InvoiceMatching.judge_joint_pair/4`).

  The inbox shows less than it recommends: an item put aside until a day is hidden by its page, not by
  `recommendations/3`.
  """

  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.RegressionPredictor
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
  @type proposal :: %{
          transactions: place(),
          invoices: place(),
          inbox: :this | :another | :none,
          kept_by: String.t() | nil,
          features: %ParametrizedResult{} | nil,
          score: float() | nil,
          joint: joint() | nil
        }

  @typedoc "What kept the pass from linking a group with this pair, seen from either side."
  @type joint :: %{invoice: atom(), transfer: atom()}

  @typedoc "Pairs the inbox recommends, those the pass linked just now and those it linked in earlier hours."
  @type pairs :: %{
          recommended: [History.pair()],
          made_now: [History.pair()],
          made_earlier: [History.pair()]
        }

  # What the pages load for matching (`transaction_suggestions` of both resources).
  @invoices %{
    cost: {CostInvoice, [:effective_amount, :transactions, :reconciliation_status]},
    sales:
      {SalesInvoice,
       [
         :effective_amount_due,
         :outstanding_amount,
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

  @doc """
  Where the invoice and the transaction of a pair stand in each other's list and in the inbox, their
  score, and what kept the pass from linking them: nil when it did. A pair without the dates the model
  compares has no features and no score. `several?` says whether history has others for one of the two.
  """
  @spec look(:cost | :sales, History.pair(), pairs(), boolean(), Scope.t()) :: proposal()
  def look(side, {invoice_id, transaction_id} = pair, pairs, several?, scope) do
    {resource, load} = @invoices[side]
    invoice = Ash.get!(resource, invoice_id, load: load, scope: scope)

    transaction =
      Finances.get_transaction!(transaction_id, load: [:reconciliation_status], scope: scope)

    transactions = InvoiceMatching.get_potential_transactions_for_invoice(invoice, scope)
    invoices = InvoiceMatching.get_potential_invoices_for_transaction(transaction, scope)

    features =
      if Windowing.date_window(invoice),
        do: ParametrizedResult.generate_parametrized_result(invoice, transaction)

    %{
      transactions: rank(transactions, transaction_id) || missing(invoice, transaction),
      invoices: rank(invoices, invoice_id) || missing_invoice(invoice, transaction, scope),
      inbox: inbox(pair, pairs.recommended),
      kept_by: if(pair not in pairs.made_now, do: kept_by(invoice, transaction, pairs, scope)),
      features: features,
      score: features && RegressionPredictor.score(features),
      joint: if(several?, do: joint(resource, invoice, transaction, scope))
    }
  end

  defp inbox(pair, recommended) do
    cond do
      pair in recommended -> :this
      shares_record?(recommended, pair) -> :another
      true -> :none
    end
  end

  defp joint(resource, invoice, transaction, scope) do
    judged = InvoiceMatching.judge_joint_pair(resource, invoice.id, transaction.id, scope)

    word = fn
      :certain -> :certain
      {:uncertain, reason} -> reason
    end

    %{invoice: word.(judged.invoice), transfer: word.(judged.transfer)}
  end

  defp kept_by(%resource{} = invoice, transaction, pairs, scope) do
    pair = {invoice.id, transaction.id}

    case InvoiceMatching.judge_pair(resource, invoice.id, transaction.id, scope) do
      :certain ->
        if shares_record?(pairs.made_now, pair), do: "outranked", else: "nothing"

      {:uncertain, :not_a_candidate} ->
        condition = missing_invoice(invoice, transaction, scope)

        if condition in [:transaction_not_pending, :invoice_not_pending] and
             shares_record?(pairs.made_earlier, pair),
           do: "taken_earlier",
           else: "not_a_candidate:#{condition}"

      {:uncertain, reason} ->
        to_string(reason)
    end
  end

  defp shares_record?(pairs, {invoice_id, transaction_id}),
    do: Enum.any?(pairs, fn {i, t} -> i == invoice_id or t == transaction_id end)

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

      not within?(transaction.booking_date, window) and
          not candidate?(invoice, exact_payment(invoice, transaction)) ->
        :outside_dates

      candidate?(invoice, transaction) ->
        :unexplained

      candidate?(invoice, %{transaction | amount: Money.negate!(transaction.amount)}) ->
        :direction

      true ->
        :amount
    end
  end

  # What only its dates and its title can keep out: a late payment is a candidate when it names the invoice.
  defp exact_payment(invoice, transaction), do: %{transaction | amount: ParametrizedResult.invoice_amount(invoice)}

  defp refund?(%CostInvoice{effective_amount: amount}), do: Money.positive?(amount)
  defp refund?(%SalesInvoice{}), do: false

  defp within?(date, {from, to}), do: Date.compare(date, from) != :lt and Date.compare(date, to) != :gt

  defp candidate?(invoice, transaction), do: Windowing.pre_filter_invoice_transactions(invoice, [transaction]) != []
end
