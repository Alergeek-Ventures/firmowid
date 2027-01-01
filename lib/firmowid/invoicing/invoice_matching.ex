defmodule Firmowid.Invoicing.InvoiceMatching do
  @moduledoc """
  Invoice-transaction matching orchestration.

  Handles automatic and manual matching of invoices (sales and cost)
  to bank transactions. Uses the ML-based scoring from
  `Firmowid.Invoicing.Matching` sub-modules for prediction.
  """

  alias Firmowid.Degradation
  alias Firmowid.ErrorKind
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Changes.AssignTransferAmounts
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CollectivePayment
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query
  require Ash.Sort
  require Logger

  defmodule PassError do
    @moduledoc """
    What automatic matching could not do in one pass, after it did the rest. `error_kinds` are the
    `Firmowid.ErrorKind` of each distinct failure and `counts` the records that failed with each; the
    log names the records.
    """
    defexception [:count, :error_kinds, :counts]

    @type t :: %__MODULE__{
            count: pos_integer(),
            error_kinds: [String.t(), ...],
            counts: %{String.t() => pos_integer()}
          }

    @impl true
    def message(%{count: count, error_kinds: error_kinds}),
      do: "Automatic matching failed for #{count} record(s), named in the log: " <> Enum.join(error_kinds, "; ")
  end

  @type recommendation :: {invoice :: struct(), Transaction.t(), score :: float()}

  @typedoc "Names an invoice among both kinds: nothing keeps a cost and a sales invoice from sharing an id."
  @type invoice_key :: {CostInvoice | SalesInvoice, Ash.UUID.t()}

  @typedoc "What failed on a record, which its resource and id name, or on a rule of its kind."
  @type failure :: {key :: {module(), Ash.UUID.t() | :rule | :joint_payment}, error :: term()}

  # Whoever uploads an invoice on a transaction's page says which payment it
  # belongs to, so that pair needs far less certainty than automatic matching.
  @uploaded_invoice_link_threshold 0.9

  # Transfers booked before parts were settled automatically wait for a person, as they did.
  @payer_splits_from ~D[2026-12-28]

  # What the judgement and the split of a payment read of a transaction, besides its amount.
  @judged_transaction_fields [
    :creditor_name,
    :creditor_account,
    :debtor_name,
    :debtor_account,
    :booking_date,
    :value_date,
    :remittance_information_unstructured
  ]

  @doc "Builds the scope automatic matching runs with for one organization."
  @spec matcher_scope(Ash.UUID.t()) :: Scope.t()
  def matcher_scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :invoice_matcher},
      tenant: organization_id
    }
  end

  @doc """
  Returns potential transactions for an invoice, scored and sorted by match likelihood.

  Combines unmatched transactions with already-attached ones and scores them
  using the ML regression predictor. A person chooses from this list, so it holds more than automatic
  matching and the inbox consider (`Matching.Windowing.pre_filter_proposals/2`).

  A cost invoice the seller refunds gets the incoming transfers that may be the refund
  (`Matching.Refund`), also when it was paid before a correction. A sales invoice with nothing left to
  receive has none, as in `payable_sales_invoices/0`.
  """
  @spec get_potential_transactions_for_invoice(struct(), Scope.t()) :: [{struct(), float()}]
  def get_potential_transactions_for_invoice(%CostInvoice{effective_amount: %Money{} = amount} = invoice, scope) do
    refunded = Matching.Refund.load(invoice, scope)

    # An outgoing transfer never settles an invoice the seller refunds: of those only the linked ones stay.
    payments =
      cond do
        Money.positive?(amount) ->
          []

        Matching.Refund.owed(refunded) ->
          score_and_sort_transactions(invoice, refunded.transactions)

        # The transfer that paid the invoice before its correction is as large as the invoice was then.
        missing = Matching.Refund.missing_payment(refunded) ->
          potential_transactions(%{invoice | effective_amount: missing}, scope)

        true ->
          potential_transactions(invoice, scope)
      end

    case potential_refunds(refunded, scope) do
      [] -> payments
      refunds -> Enum.sort_by(payments ++ refunds, fn {_transaction, score} -> score end, :desc)
    end
  end

  def get_potential_transactions_for_invoice(%SalesInvoice{effective_amount_due: %Money{} = amount} = invoice, scope) do
    if Money.positive?(amount), do: potential_transactions(invoice, scope), else: []
  end

  def get_potential_transactions_for_invoice(invoice, scope), do: potential_transactions(invoice, scope)

  # The pending transfers that may be the refund the invoice from `Matching.Refund.load/2` is owed.
  defp potential_refunds(invoice, scope) do
    case invoice |> Matching.Refund.documents() |> Enum.map(&Matching.Windowing.date_window/1) do
      [] ->
        []

      windows ->
        pending =
          Finances.list_transactions!(
            %{
              date_from: windows |> Enum.map(&elem(&1, 0)) |> Enum.min(Date),
              date_to: windows |> Enum.map(&elem(&1, 1)) |> Enum.max(Date),
              reconciliation: :pending
            },
            query: Ash.Query.filter(Transaction, amount[:amount] > 0),
            load: [:amount],
            scope: scope
          )

        for {_document, transaction, score} <- Matching.Refund.pairs([invoice], pending),
            do: {transaction, score}
    end
  end

  defp best_first({invoice, transaction, score}), do: {-score, invoice.id, transaction.id}

  @doc """
  Whether the transfer still is a refund the inbox may propose for the invoice: the seller owes it, the
  transfer fits it and nobody refused the pair.
  """
  @spec refund_candidate?(CostInvoice.t(), Transaction.t(), Scope.t()) :: boolean()
  def refund_candidate?(%CostInvoice{id: id}, transaction, scope) do
    pairs =
      CostInvoice
      |> Ash.Query.filter(id == ^id)
      |> Matching.Refund.awaiting([transaction], scope)
      |> Matching.Refund.pairs([transaction])

    refusals =
      Matching.Refusals.load(for({invoice, _transaction, _score} <- pairs, do: invoice), scope)

    Enum.any?(pairs, fn {invoice, transaction, _score} ->
      not Matching.Refusals.refused?(refusals, invoice, transaction)
    end)
  end

  @doc """
  Whether the invoice, with `:reconciliation_status` loaded, still takes the transfer proposed for it. A
  refund is asked about again as when it was proposed, since a paid invoice takes no other transfer.
  """
  @spec takes_transfer?(CostInvoice.t() | SalesInvoice.t(), Transaction.t(), Scope.t()) ::
          boolean()
  def takes_transfer?(%CostInvoice{} = invoice, %{amount: amount} = transaction, scope) do
    if Money.positive?(amount),
      do: refund_candidate?(invoice, transaction, scope),
      else: invoice.reconciliation_status == :pending
  end

  def takes_transfer?(invoice, _transaction, _scope), do: invoice.reconciliation_status == :pending

  defp potential_transactions(invoice, scope) do
    case Matching.Windowing.search_window(invoice) do
      nil ->
        []

      {date_from, date_to} ->
        unmatched_transactions =
          Finances.list_transactions!(
            %{date_from: date_from, date_to: date_to, reconciliation: :pending},
            load: [:amount],
            # Equally scored transactions keep this order.
            query: [sort: [id: :asc]],
            scope: scope
          )

        # A linked transaction needs no proposal: one outside the narrower window, such as an
        # instalment, stays without a score.
        attached_transactions =
          Matching.Windowing.pre_filter_invoice_transactions(
            invoice,
            Map.get(invoice, :transactions, [])
          )

        invoice
        |> Matching.Windowing.pre_filter_proposals(unmatched_transactions)
        |> Enum.concat(attached_transactions)
        |> Enum.uniq_by(& &1.id)
        |> score(invoice)
        |> sort_by_score()
    end
  end

  @doc """
  Returns unresolved invoices using the same candidate window and scores as invoice-to-transaction
  suggestions, for an incoming transfer also the cost invoices whose refund it may be. Such an invoice
  has the values of the document behind the refund (`Matching.Refund.shown/1`).
  """
  @spec get_potential_invoices_for_transaction(Transaction.t(), Scope.t()) :: [
          {struct(), float()}
        ]
  def get_potential_invoices_for_transaction(%Transaction{id: id}, scope) do
    case Finances.list_transactions!(%{ids: [id], reconciliation: :pending},
           load: [:amount],
           scope: scope
         ) do
      [transaction] ->
        invoices = pending_invoices_for_transaction(transaction, scope)

        suggestions =
          for invoice <- invoices,
              {_transaction, score} <-
                invoice
                |> Matching.Windowing.pre_filter_proposals([transaction])
                |> score(invoice) do
            {invoice, score}
          end

        # Equally scored invoices keep the order of the read: the newest issue date first, then the id.
        # Sales go before the refunds of cost invoices.
        Enum.sort_by(
          suggestions ++ potential_refunded_invoices(transaction, scope),
          fn {_invoice, score} -> score end,
          :desc
        )

      [] ->
        []
    end
  end

  @doc """
  The client's invoice an overpaid transfer may pay next: of those waiting for payment, one it is linked
  to already, then the one due the earliest.
  """
  @spec next_invoice_for_overpayment(Transaction.t(), Scope.t()) :: SalesInvoice.t() | nil
  def next_invoice_for_overpayment(%Transaction{overpaid?: true} = transaction, scope) do
    paid =
      Ash.load!(
        transaction.sales_invoices,
        [:effective_counterparty_id, :effective_buyer_display_name_label],
        scope: scope
      )

    ids = Enum.map(paid, & &1.id)
    clients = for %{effective_counterparty_id: id} when is_binary(id) <- paid, do: id
    names = Enum.map(paid, & &1.effective_buyer_display_name_label)

    query =
      SalesInvoice
      |> Ash.Query.filter(do: SalesInvoice.payable_filter())
      |> Ash.Query.filter(
        outstanding_amount[:amount] > 0 and
          (effective_counterparty_id in ^clients or effective_buyer_display_name_label in ^names)
      )
      |> Ash.Query.sort([
        {Ash.Sort.expr_sort(id in ^ids, :boolean), :desc},
        effective_due_date: :asc,
        id: :asc
      ])
      |> Ash.Query.limit(1)

    %{
      reconciliation: :pending,
      submission: :confirmed,
      currency: to_string(transaction.amount.currency)
    }
    |> Invoicing.list_sales_invoices!(
      query: query,
      load: [:outstanding_amount, :effective_due_date],
      scope: scope
    )
    |> List.first()
  end

  def next_invoice_for_overpayment(%Transaction{}, _scope), do: nil

  # The model compares amounts without their sign, so a refund the seller owes would take an
  # outgoing transfer of the same size for its payment. Refunds have a path of their own, where
  # only incoming transfers are compared: `Matching.Refund.awaiting/3`.
  defp payable_cost_invoices, do: Ash.Query.filter(CostInvoice, effective_amount[:amount] <= 0)

  defp potential_refunded_invoices(transaction, scope) do
    pairs =
      CostInvoice
      |> Matching.Refund.awaiting([transaction], scope)
      |> Matching.Refund.pairs([transaction])

    for {document, _transaction, score} <- pairs, do: {document, score}
  end

  # For the same reason an incoming transfer must not pay a sales invoice whose deductions exceed
  # its total, so that we owe the buyer.
  defp payable_sales_invoices do
    SalesInvoice
    |> Ash.Query.filter(do: SalesInvoice.payable_filter())
    |> Ash.Query.filter(effective_amount_due[:amount] > 0)
  end

  @doc """
  The ids of the given invoices one of whose corrections has a transaction.

  The lists of unpaid invoices take such an invoice for settled, though it stays pending, so
  automatic matching leaves it for a person. A collective correction does not count, here as there:
  it covers many invoices, and a transfer on it settles none of them.
  """
  @spec settled_through_correction([CostInvoice.t() | SalesInvoice.t()], Scope.t()) ::
          MapSet.t(Ash.UUID.t())
  def settled_through_correction(invoices, scope) do
    for {module, invoices} <- Enum.group_by(invoices, & &1.__struct__),
        invoice <- list_settled_through_correction(module, Enum.map(invoices, & &1.id), scope),
        into: MapSet.new(),
        do: invoice.id
  end

  defp list_settled_through_correction(CostInvoice, ids, scope) do
    query = Ash.Query.filter(CostInvoice, exists(correction_invoices, exists(transactions, true)))
    Invoicing.list_cost_invoices!(%{ids: ids}, query: query, scope: scope)
  end

  defp list_settled_through_correction(SalesInvoice, ids, scope) do
    query = Ash.Query.filter(SalesInvoice, exists(corrections, exists(transactions, true)))
    Invoicing.list_sales_invoices!(%{ids: ids}, query: query, scope: scope)
  end

  defp pending_invoices_for_transaction(transaction, scope) do
    case Decimal.compare(Money.to_decimal(transaction.amount), Decimal.new(0)) do
      :lt ->
        Invoicing.list_cost_invoices!(%{reconciliation: :pending, merge_corrections: true},
          query: payable_cost_invoices(),
          load: [
            :effective_amount,
            :unpaid_rest,
            :outstanding_amount,
            :effective_seller_display_name,
            :effective_due_date
          ],
          scope: scope
        )

      :gt ->
        Invoicing.list_sales_invoices!(
          %{reconciliation: :pending, submission: :confirmed},
          query: payable_sales_invoices(),
          load: [
            :effective_amount_due,
            :outstanding_amount,
            :effective_buyer_display_name_label,
            :effective_due_date,
            sales_invoice_items: [:name]
          ],
          scope: scope
        )

      :eq ->
        []
    end
  end

  @doc """
  Pending invoices of both sides, each with one pending transaction and each transaction once,
  scoring at least `min_score`, best first, without the pairs a person refused
  (`Matching.Refusals`). `Matching.Pairing` says how they are chosen when several fit. A cost invoice
  with an incoming transfer is a refund, as `Matching.Refund.shown/1` gives it, and may be paid already.
  """
  @spec recommendations([Transaction.t()], Scope.t(), float()) :: [recommendation()]
  def recommendations(pending_transactions, scope, min_score) do
    cost_invoices =
      Invoicing.list_cost_invoices!(%{reconciliation: :pending, merge_corrections: true},
        query: payable_cost_invoices(),
        load: [
          :effective_amount,
          :unpaid_rest,
          :effective_seller_display_name,
          :effective_seller,
          :effective_due_date
        ],
        scope: scope
      )

    sales_invoices =
      Invoicing.list_sales_invoices!(
        %{reconciliation: :pending, submission: :confirmed},
        query: payable_sales_invoices(),
        load: [
          :effective_buyer_display_name_label,
          :effective_amount_due,
          :outstanding_amount,
          :effective_due_date
        ],
        scope: scope
      )

    invoices = cost_invoices ++ sales_invoices
    refunds = Matching.Refund.awaiting(CostInvoice, pending_transactions, scope)
    refusals = Matching.Refusals.load(invoices ++ refunds, scope)
    refused? = &Matching.Refusals.refused?(refusals, &1, &2)

    refund_pairs =
      for {invoice, transaction, score} = pair <-
            Matching.Refund.pairs(refunds, pending_transactions),
          score >= min_score,
          not refused?.(invoice, transaction),
          do: pair

    share(
      refund_pairs,
      pending_transactions,
      &recommendations_for(&1, &2, refused?, min_score),
      invoices
    )
  end

  defp share([], transactions, ordinary, invoices), do: ordinary.(invoices, transactions)

  # Gives a transfer that fits both an ordinary invoice and a refund to the better pair, and to the
  # ordinary one when they are equal: a paid sale shown as unpaid leads to a reminder to a client who
  # paid. Only an invoice that lost its transfer this way is compared again, with those nobody took.
  defp share(refund_pairs, transactions, ordinary, invoices) do
    refunds = refund_pairs |> Matching.Pairing.choose() |> Map.new(&{transaction_id(&1), &1})

    {lost, kept} =
      invoices
      |> ordinary.(transactions)
      |> Enum.split_with(fn {_invoice, %{id: id}, score} ->
        match?({_document, _transaction, better} when better > score, refunds[id])
      end)

    taken = Enum.map(lost ++ kept, &transaction_id/1)

    kept =
      kept ++
        ordinary.(
          for({invoice, _, _} <- lost, do: invoice),
          Enum.reject(transactions, &(&1.id in taken))
        )

    taken = Enum.map(kept, &transaction_id/1)

    refunds =
      refund_pairs |> Enum.reject(&(transaction_id(&1) in taken)) |> Matching.Pairing.choose()

    Enum.sort_by(kept ++ refunds, &best_first/1)
  end

  defp transaction_id({_invoice, transaction, _score}), do: transaction.id

  @doc """
  The same as `recommendations/3` for the given invoices or documents of pro formas, with the
  amounts matching compares loaded, leaving out the pairs `refused?` tells do not belong together.
  """
  @spec recommendations_for(
          [struct()],
          [Transaction.t()],
          (struct(), Transaction.t() -> boolean()),
          float()
        ) ::
          [recommendation()]
  def recommendations_for(invoices, pending_transactions, refused?, min_score) do
    transaction_index = Matching.Windowing.index(pending_transactions)
    best_first = fn {invoice, transaction, score} -> {-score, invoice.id, transaction.id} end

    pairs =
      for invoice <- invoices,
          {transaction, score} <- scored_transactions(invoice, transaction_index),
          score >= min_score,
          not refused?.(invoice, transaction),
          do: {invoice, transaction, score}

    pairs |> Enum.sort_by(best_first) |> Matching.Pairing.choose() |> Enum.sort_by(best_first)
  end

  @doc """
  Auto-matches all unmatched cost invoices for an organization. A pair that fails is left out and
  the others are still matched, except with a transfer that an invoice which failed might have fitted
  (`unrivalled_pairs_of/4`), and when what the rule needs cannot be read, only the pairs the model is
  sure of are linked; the error tells about all that failed.
  """
  @spec match_cost_invoices(Scope.t()) :: :ok | {:error, PassError.t()}
  def match_cost_invoices(scope) do
    invoices = all_invoices_to_match(CostInvoice, scope)
    transactions = list_pending_transactions(scope)
    {rule, failures} = attempt_rule(CostInvoice, invoices, transactions, scope)

    match_invoices(invoices, transactions, [], failures, rule, scope)
  end

  defp cost_invoices_to_match(query, scope) do
    Invoicing.list_cost_invoices!(
      %{
        date_from: ~D[1970-01-01],
        date_to: ~D[2100-01-01],
        date_field: :due_date,
        reconciliation: :pending,
        merge_corrections: true
      },
      query: query,
      load: [:effective_amount, :unpaid_rest],
      scope: scope
    )
  end

  @doc """
  Links a cost invoice uploaded on a transaction's page to that transaction
  when they score above 90%. Otherwise the invoice stays pending, among the
  transaction's suggestions when it falls within their window. So does a pair with a
  contradiction whoever uploaded the file should see: the title names another invoice, the
  transfer went to another seller's account or a person refused the pair.

  The invoice is saved by now, so a failure must not fail its upload. It is reported here
  (`Firmowid.Degradation`), because nothing may try the pair again: the hourly pass links only pairs
  that score higher.

  A payment months late that names the invoice is linked here, though automatic matching only
  proposes it: a person chose the transaction.
  """
  @spec match_cost_invoice_to_transaction(Ash.UUID.t(), Ash.UUID.t(), Scope.t()) :: :ok
  def match_cost_invoice_to_transaction(cost_invoice_id, transaction_id, scope) do
    records = [%CostInvoice{id: cost_invoice_id}, %Transaction{id: transaction_id}]

    case attempt(records, fn -> link_uploaded(cost_invoice_id, transaction_id, scope) end) do
      {:ok, _result} -> :ok
      {:error, {_key, error}} -> Degradation.report(error, :uploaded_invoice_link)
    end
  rescue
    # A lost database connection, which `attempt/2` lets through.
    error -> Degradation.report(error, :uploaded_invoice_link)
  end

  defp link_uploaded(cost_invoice_id, transaction_id, scope) do
    # Automatic matching may have linked the invoice elsewhere already, and the
    # transaction may have stopped taking invoices (a salary, say) meanwhile.
    invoices =
      Invoicing.list_cost_invoices!(%{ids: [cost_invoice_id], reconciliation: :pending},
        query: payable_cost_invoices(),
        load: [:effective_amount, :unpaid_rest],
        scope: scope
      )

    transactions =
      %{ids: [transaction_id]}
      |> Finances.list_transactions!(load: [:amount, :invoice_matchable?], scope: scope)
      |> Enum.filter(& &1.invoice_matchable?)

    with [invoice] <- invoices,
         true <- Enum.empty?(settled_through_correction(invoices, scope)),
         [{transaction, prediction_score}]
         when prediction_score > @uploaded_invoice_link_threshold <-
           score_and_sort_transactions(invoice, transactions),
         false <- Matching.Certainty.contradicted?(invoice, transaction),
         :certain <- judge_by_history(invoices, scope).(invoice, transaction) do
      # A second document of one transfer may be uploaded for it.
      link_unsettled(transaction, [invoice], auto_match(prediction_score), scope, transaction: :matchable)
    else
      _unsure -> {:ok, :left_for_person}
    end
  end

  @doc """
  Settles the pending transfers whose titles name several invoices. Returns them all, settled or
  not, the other pending transactions, and the failures.

  Such a transfer pays the invoices its title names, not the one that looks most like it, so the
  model must never get it. It is settled when it pays them all in full or the payer split it in
  KSeF, unless a person refused one of those pairs or one of the invoices is paid through its
  correction; else it waits for a person.
  """
  @spec settle_collective_payments(Scope.t()) ::
          {[Transaction.t()], [Transaction.t()], [failure()]}
  def settle_collective_payments(scope) do
    {collective, others} =
      scope |> list_transactions_to_match() |> CollectivePayment.split(scope)

    CollectivePayment.fetch(collective, scope)

    failures =
      for transaction <- collective,
          {:error, failure} <- [
            attempt([transaction], fn -> settle_collective_payment(transaction, scope) end)
          ],
          do: failure

    {collective, others, failures}
  end

  defp settle_collective_payment(transaction, scope) do
    with {:ok, proposal} <- CollectivePayment.propose(transaction, scope),
         true <- settles_itself?(proposal, transaction),
         invoices = Enum.map(proposal.lines, & &1.invoice),
         true <- Enum.empty?(settled_through_correction(invoices, scope)),
         refusals = Matching.Refusals.load(invoices, scope),
         false <- Enum.any?(invoices, &Matching.Refusals.refused?(refusals, &1, transaction)) do
      link_unsettled(transaction, invoices, %{source: :collective_identifier}, scope,
        links: CollectivePayment.certain_links(proposal)
      )
    else
      _undecided -> {:ok, :left_for_person}
    end
  end

  defp settles_itself?(proposal, transaction) do
    CollectivePayment.exact?(proposal) or
      (CollectivePayment.split_by_payer?(proposal) and
         Matching.StartDate.reached?(transaction, @payer_splits_from))
  end

  @doc """
  Auto-matches all unmatched sales invoices for an organization, with failures as in
  `match_cost_invoices/1`. First it frees what transfers paid of invoices a correction lowered since.
  """
  @spec match_sales_invoices(Scope.t()) :: :ok | {:error, PassError.t()}
  def match_sales_invoices(scope) do
    release_failures = release_overpaid_amounts(scope)
    {collective, transactions, failures} = settle_collective_payments(scope)
    invoices = all_invoices_to_match(SalesInvoice, scope)
    {rule, rule_failures} = attempt_rule(SalesInvoice, invoices, transactions, scope)

    match_invoices(
      invoices,
      transactions,
      collective,
      release_failures ++ rule_failures ++ failures,
      rule,
      scope
    )
  end

  # Here and not where a correction is issued: one takes effect in several ways, such as when KSeF
  # accepts it, with an import or as a share of a collective one.
  defp release_overpaid_amounts(scope) do
    for invoice <-
          Invoicing.list_sales_invoices!(%{}, query: overpaid_sales_invoices(), scope: scope),
        {:error, failure} <- [
          attempt([invoice], fn ->
            Invoicing.release_sales_invoice_overpaid_amount(invoice, scope)
          end)
        ],
        do: failure
  end

  # Only a correction lowers the amount due of an issued invoice. Without `is_corrected` the amounts of
  # every invoice paid so far would be worked out each hour. One may also change the currency, and then
  # the parts cannot be compared with it.
  defp overpaid_sales_invoices do
    Ash.Query.filter(
      SalesInvoice,
      is_corrected and exists(transactions_join_assoc, amount[:amount] > 0) and
        not exists(transactions_join_assoc, is_nil(amount)) and
        transferred_amount[:currency] == effective_amount_due[:currency] and
        transferred_amount[:amount] > effective_amount_due[:amount]
    )
  end

  defp sales_invoices_to_match(query, scope) do
    Invoicing.list_sales_invoices!(
      %{reconciliation: :pending, submission: :confirmed, date_field: :due_date},
      query: query,
      load: [:effective_buyer_display_name_label, :effective_amount_due, :outstanding_amount],
      scope: scope
    )
  end

  # Narrowed by its query, not its arguments: given ids, the list of sales invoices has other rules.
  defp invoices_to_match(CostInvoice, ids, scope),
    do: payable_cost_invoices() |> Ash.Query.filter(id in ^ids) |> cost_invoices_to_match(scope)

  defp invoices_to_match(SalesInvoice, ids, scope),
    do: payable_sales_invoices() |> Ash.Query.filter(id in ^ids) |> sales_invoices_to_match(scope)

  defp all_invoices_to_match(CostInvoice, scope), do: cost_invoices_to_match(payable_cost_invoices(), scope)

  defp all_invoices_to_match(SalesInvoice, scope), do: sales_invoices_to_match(payable_sales_invoices(), scope)

  @doc """
  What `match_cost_invoices/1` or `match_sales_invoices/1`, run now, would hold against linking the
  pair: the first of their rules that leaves it for a person, `:failed` when they would fail on it, or
  `:certain`. Links nothing. The last reasons are `:rival` and `:possible_refund`: no rule is against the
  pair, but another pair of its invoice or of its transaction is just as certain, or an invoice that fails
  might be the one the transaction pays (`unrivalled_pairs_of/4`), or a group with one of them is just as
  certain (`Matching.JointPayment`), or the transaction may be what a seller gives back.
  """
  @spec judge_pair(CostInvoice | SalesInvoice, Ash.UUID.t(), Ash.UUID.t(), Scope.t()) ::
          Matching.Certainty.judgement()
  def judge_pair(resource, invoice_id, transaction_id, scope) do
    {collective, transactions} = pending_transactions_of(resource, scope)

    this? = &(&1.id == transaction_id)
    invoices = invoices_to_match(resource, [invoice_id], scope)

    cond do
      Enum.any?(collective, this?) ->
        {:uncertain, :collective_payment}

      not Enum.empty?(settled_through_correction(invoices, scope)) ->
        {:uncertain, :settled_through_correction}

      true ->
        # What the pass reads, though of one invoice: another one may be a rival by it.
        rule = load_rule(resource, all_invoices_to_match(resource, scope), transactions, scope)

        with :certain <- judge_candidate(invoices, Enum.filter(transactions, this?), rule, scope),
             :certain <- judge_rivals(invoices, transactions, rule, scope),
             :certain <- judge_refunds(resource, Enum.filter(transactions, this?), scope),
             do:
               judge_groups(
                 resource,
                 [invoice: invoice_id, transaction: transaction_id],
                 transactions,
                 collective,
                 scope
               )
    end
  end

  @doc """
  What keeps the pass, run now, from linking the pair as a part of a group (`Matching.JointPayment`),
  seen from the invoice and from the transfer: `:certain` from the side that would link it. Links nothing.
  """
  @spec judge_joint_pair(CostInvoice | SalesInvoice, Ash.UUID.t(), Ash.UUID.t(), Scope.t()) ::
          %{invoice: Matching.Certainty.judgement(), transfer: Matching.Certainty.judgement()}
  def judge_joint_pair(resource, invoice_id, transaction_id, scope) do
    {collective, transactions} = pending_transactions_of(resource, scope)
    invoices = resource |> all_invoices_to_match(scope) |> without_settled(scope)
    {convertible, unconvertible} = split_unconvertible(transactions, invoices)
    rule = load_rule(resource, all_invoices_to_match(resource, scope), transactions, scope)
    {certain, failed} = certain_pairs(invoices, convertible, rule, scope)

    {{found, groups}, group_failures} =
      attempt_groups(invoices, fn ->
        with_groups(joint_payments(invoices, transactions, scope), collective, scope)
      end)

    unrivalled = unrivalled_groups(groups, certain)

    invoice = Enum.find(found.joint.invoices, &(&1.id == invoice_id))
    transaction = Enum.find(found.joint.transactions, &(&1.id == transaction_id))

    judge = fn
      {:error, reason}, _group ->
        {:uncertain, reason}

      {:ok, partners}, group ->
        group = Enum.map(partners, group)

        cond do
          {invoice, transaction} not in group -> {:uncertain, :another_set}
          unjudged?(group, failed, unconvertible) -> {:uncertain, :failed}
          true -> judge_group(group, groups, unrivalled, found.joint, scope)
        end
    end

    if group_failures == [],
      do: judge_sides(found.joint, invoice, transaction, judge),
      else: %{invoice: {:uncertain, :failed}, transfer: {:uncertain, :failed}}
  end

  defp judge_group([{%resource{}, _transaction} | _] = group, groups, unrivalled, joint, scope) do
    cond do
      # A transfer of it was booked before the rule started, a person refused a pair of it, a transfer of
      # it may be a salary or an expected payment, or a collective one that waits names an invoice of it.
      group not in groups ->
        {:uncertain, :left_out}

      group not in unrivalled ->
        {:uncertain, :rival}

      Matching.JointPayment.named_by_another?(joint, group) ->
        {:uncertain, :named_by_another}

      true ->
        judge_refunds(resource, group |> Enum.map(&elem(&1, 1)) |> Enum.uniq_by(& &1.id), scope)
    end
  end

  defp judge_sides(_joint, invoice, transaction, _judge) when invoice == nil or transaction == nil,
    do: %{invoice: {:uncertain, :not_pending}, transfer: {:uncertain, :not_pending}}

  defp judge_sides(joint, invoice, transaction, judge) do
    %{
      invoice: judge.(Matching.JointPayment.transactions(joint, invoice), &{invoice, &1}),
      transfer: judge.(Matching.JointPayment.invoices(joint, transaction), &{&1, transaction})
    }
  end

  # One invoice.
  defp judge_rivals([invoice] = invoices, transactions, rule, scope) do
    # The pass leaves these transfers out before it compares the pairs.
    {transactions, _unconvertible} = split_unconvertible(transactions, invoices)

    case unrivalled_pairs_of(invoices, transactions, MapSet.new(), rule, scope) do
      {[_unrivalled], _contested, _failures} ->
        :certain

      {[], _contested, failures} ->
        if List.keymember?(failures, invoice_key(invoice), 0),
          do: {:uncertain, :failed},
          else: {:uncertain, :rival}
    end
  end

  # The pass goes on without the groups when they fail, so then none is a rival.
  defp judge_groups(resource, records, transactions, collective, scope) do
    invoices = resource |> all_invoices_to_match(scope) |> without_settled(scope)

    {{_found, groups}, _failures} =
      attempt_groups(invoices, fn ->
        with_groups(joint_payments(invoices, transactions, scope), collective, scope)
      end)

    if Enum.any?(groups, fn group -> Enum.any?(records(group), &(&1 in records)) end),
      do: {:uncertain, :rival},
      else: :certain
  end

  # At most one invoice and one transaction.
  defp judge_candidate(invoices, transactions, rule, scope) do
    judge_by_history = judge_by_history(invoices, scope)

    judge = fn ->
      judgements =
        for invoice <- invoices,
            {transaction, score} <- scored_transactions(invoice, transactions),
            do: judge(invoice, transaction, score, rule, judge_by_history)

      {:ok, List.first(judgements, {:uncertain, :not_a_candidate})}
    end

    case rescued(judge) do
      {:ok, judgement} -> judgement
      {:error, _error} -> {:uncertain, :failed}
    end
  end

  # The invoices are of one kind and all of its pending ones.
  #
  # A pair and a group (`Matching.JointPayment`) that share an invoice or a transaction are both left for
  # a person, so the groups are looked for before any pair is linked. What the pairs leave may add up only
  # then, as when a client's last invoice was paid on its own.
  defp match_invoices(invoices, transactions, collective, failures, rule, scope) do
    invoices = without_settled(invoices, scope)
    {convertible, unconvertible} = split_unconvertible(transactions, invoices)
    {certain, failed} = certain_pairs(invoices, convertible, rule, scope)

    # A group is all of something, so these are looked for among all the transfers.
    {{found, groups}, group_failures} =
      attempt_joint_payments(invoices, transactions, collective, rule, scope)

    in_groups = groups |> Enum.flat_map(&records/1) |> MapSet.new()

    # Without a pair or a group there is nothing a refund could rival.
    {refunds, refund_failures} =
      if certain == [] and groups == [],
        do: {[], []},
        else: refund_pairs(hd(invoices).__struct__, convertible, scope)

    claims = certain ++ refunds
    {unrivalled, _contested} = without_rivals(certain, claims, failed)
    pairs = Enum.reject(unrivalled, fn pair -> Enum.any?(records([pair]), &(&1 in in_groups)) end)
    results = Enum.map(pairs, &{&1, link_certain(&1, scope)})

    # A pair that was not linked still has a claim to its sides.
    linked = for {pair, {:ok, :linked}} <- results, do: pair

    {{found, groups}, regroup_failures} =
      if linked == [],
        do: {{found, groups}, []},
        else:
          attempt_groups(invoices, fn ->
            with_groups(%{found | joint: without_linked(found.joint, linked)}, collective, scope)
          end)

    group_results =
      groups
      |> unrivalled_groups(claims -- linked)
      |> Enum.reject(
        &(unjudged?(&1, failed, unconvertible) or
            Matching.JointPayment.named_by_another?(found.joint, &1))
      )
      |> Enum.map(&link_group(&1, scope))

    link_failures =
      for {:error, failure} <- Enum.map(results, &elem(&1, 1)) ++ group_results, do: failure

    pass_result(
      link_failures ++
        refund_failures ++
        unconvertible ++ failures(failed) ++ group_failures ++ regroup_failures ++ failures
    )
  end

  # What was found, with its groups. Groups compete with the pairs of the rule, so without it none is
  # linked. When they fail themselves, the pass goes on without them.
  defp attempt_joint_payments(_invoices, _transactions, _collective, nil, _scope), do: {{no_joint_payments(), []}, []}

  defp attempt_joint_payments(invoices, transactions, collective, _rule, scope) do
    attempt_groups(invoices, fn ->
      with_groups(joint_payments(invoices, transactions, scope), collective, scope)
    end)
  end

  defp with_groups(found, collective, scope), do: {found, certain_groups(found, collective, scope)}

  defp attempt_groups(invoices, fun) do
    case rescued(fn -> {:ok, fun.()} end) do
      {:ok, found} ->
        {found, []}

      {:error, error} ->
        Logger.warning("Automatic matching goes without joint_payment: #{ErrorKind.classify(error)}")

        {{no_joint_payments(), []}, [{{hd(invoices).__struct__, :joint_payment}, error}]}
    end
  end

  defp without_linked(joint, pairs) do
    Matching.JointPayment.claim(
      joint,
      Enum.map(pairs, fn {invoice, _, _} -> invoice.id end),
      Enum.map(pairs, fn {_, transaction, _} -> transaction.id end)
    )
  end

  # Whether a transfer of the group could not be judged, or might pay an invoice that could not be.
  defp unjudged?(group, failed, unconvertible) do
    Enum.any?(group, fn {_invoice, transaction} ->
      List.keymember?(unconvertible, {Transaction, transaction.id}, 0) or
        Enum.any?(failed, fn {invoice, _failure} ->
          Matching.Windowing.comparable?(invoice, transaction)
        end)
    end)
  end

  # `Changes.AssignTransferAmounts` works out the part of each link, as for a pair. The parts of a group
  # are all that its transfers have left and all that its invoices ask for, and undoing one link leaves
  # the right rest.
  defp link_group(group, scope) do
    {invoices, transactions} = Enum.unzip(group)
    [first | _] = invoices = Enum.uniq_by(invoices, & &1.id)
    transactions = Enum.uniq_by(transactions, & &1.id)

    result =
      attempt(invoices ++ transactions, fn ->
        link_unsettled(transactions, invoices, %{source: :joint_payment}, scope,
          still?: &still_group?(invoices, &1, scope)
        )
      end)

    if result == {:ok, :linked},
      do: Logger.info("Matched #{length(group)} pairs together, invoice #{first.id} among them")

    result
  end

  # A group is all of something, so it is looked for again among everything that is pending under the
  # lock, with what its transfers have left there. So are the pairs that compete with it: the pass knew
  # those of the records it had read.
  defp still_group?([%resource{} | _] = invoices, transactions, scope) do
    group =
      MapSet.new(for invoice <- invoices, transaction <- transactions, do: {invoice.id, transaction.id})

    fresh = Map.new(transactions, &{&1.id, &1})
    {collective, pending} = pending_transactions_of(resource, scope)
    pending = Enum.map(pending, &Map.get(fresh, &1.id, &1))
    payable = resource |> all_invoices_to_match(scope) |> without_settled(scope)

    {certain, failed, unconvertible} = rivals_of_group(invoices, fresh, payable, pending, scope)

    found = joint_payments(payable, pending, scope)

    found
    |> certain_groups(collective, scope)
    |> unrivalled_groups(certain)
    |> Enum.reject(
      &(unjudged?(&1, failed, unconvertible) or
          Matching.JointPayment.named_by_another?(found.joint, &1))
    )
    |> Enum.any?(fn pairs ->
      MapSet.new(pairs, fn {invoice, transaction} -> {invoice.id, transaction.id} end) == group
    end)
  end

  # The certain pairs with an invoice or a transfer of the group, and what could not be judged, as in
  # `match_invoices/6`. No other pair matters, so none is scored while the locks are held.
  defp rivals_of_group([%resource{} | _] = invoices, in_group, payable, pending, scope) do
    ids = MapSet.new(invoices, & &1.id)
    rule = load_rule(resource, payable, pending, scope)
    {convertible, unconvertible} = split_unconvertible(pending, payable)
    {own, others} = Enum.split_with(payable, &(&1.id in ids))

    {own_pairs, own_failed} = certain_pairs(own, convertible, rule, scope)

    {other_pairs, other_failed} =
      certain_pairs(others, Enum.filter(convertible, &is_map_key(in_group, &1.id)), rule, scope)

    {refunds, _failures} = refund_pairs(resource, Map.values(in_group), scope)

    {own_pairs ++ other_pairs ++ refunds, own_failed ++ other_failed, unconvertible}
  end

  # The collective transfers the pass settles or leaves for a person, and those it matches itself.
  defp pending_transactions_of(CostInvoice, scope), do: {[], list_pending_transactions(scope)}

  defp pending_transactions_of(SalesInvoice, scope),
    do: scope |> list_transactions_to_match() |> CollectivePayment.split(scope)

  # A pair settled, refused or changed since it was judged is left as it is: the next pass judges
  # both sides again.
  defp link_certain({invoice, transaction, prediction_score}, scope) do
    result =
      attempt([invoice, transaction], fn ->
        if Matching.RegressionPredictor.confident_match?(prediction_score),
          do: link_unsettled(transaction, [invoice], auto_match(prediction_score), scope),
          else: link_by_rule(transaction, invoice, prediction_score, scope)
      end)

    if result == {:ok, :linked},
      do: Logger.info("Matched invoice #{invoice.id} with transaction #{transaction.id} (score #{prediction_score})")

    result
  end

  defp link_by_rule(transaction, %resource{} = invoice, prediction_score, scope) do
    link_unsettled(
      transaction,
      [invoice],
      %{confidence_score: prediction_score, source: rule_source(resource)},
      scope,
      links: [rule_link(invoice, transaction)],
      still?: fn [transaction] -> still_by_rule?(invoice, transaction, scope) end
    )
  end

  # A payment short of the amount due lacks the banks' fee, by the limits of `Matching.OnlyOwed`, which
  # are wider than those of `Changes.AssignTransferAmounts`. So it settles the invoice whole, or the fee
  # would stay to pay.
  defp rule_link(%SalesInvoice{id: id, effective_amount_due: due}, transaction),
    do: {:sales, id, if(not Money.equal?(transaction.amount, due), do: :all)}

  defp rule_link(%CostInvoice{} = invoice, _transaction), do: invoice_ref(invoice)

  # The rule of this kind of invoice found the pair, by the other documents and payments of the
  # company, so it is asked again with what these are under the lock, the transfer too:
  # `link_unsettled/5` compares only what every judgement reads of it. The invoice is read again as the
  # pass does.
  defp still_by_rule?(%resource{id: id}, transaction, scope) do
    case invoices_to_match(resource, [id], scope) do
      [invoice] ->
        resource
        |> load_rule([invoice], [transaction], scope)
        |> judge_by_rule(invoice, transaction) == :certain and
          not Matching.Certainty.contradicted?(invoice, transaction) and
          not ([invoice]
               |> Matching.OtherSellers.load(scope)
               |> Matching.OtherSellers.paid?(invoice, transaction)) and
          judge_refunds(resource, [transaction], scope) == :certain

      [] ->
        false
    end
  end

  # Without its rule the pass still links what the model is sure of.
  defp attempt_rule(resource, invoices, transactions, scope) do
    case rescued(fn -> {:ok, load_rule(resource, invoices, transactions, scope)} end) do
      {:ok, rule} ->
        {rule, []}

      {:error, error} ->
        Logger.warning("Automatic matching goes without #{rule_source(resource)}: #{ErrorKind.classify(error)}")

        {nil, [{{resource, :rule}, error}]}
    end
  end

  # What finds the pairs of a kind of invoice whose score is too low, with all it compares them with.
  defp load_rule(CostInvoice, invoices, transactions, scope), do: Matching.OnlyFitting.load(invoices, transactions, scope)

  defp load_rule(SalesInvoice, invoices, transactions, scope), do: Matching.OnlyOwed.load(invoices, transactions, scope)

  defp rule_source(CostInvoice), do: :only_fitting
  defp rule_source(SalesInvoice), do: :only_owed

  defp judge_by_rule(nil, _invoice, _transaction), do: {:uncertain, :score}

  defp judge_by_rule(%Matching.OnlyFitting{} = fitting, invoice, transaction),
    do: Matching.OnlyFitting.judge(fitting, invoice, transaction)

  defp judge_by_rule(%Matching.OnlyOwed{} = owed, invoice, transaction) do
    if Matching.OnlyOwed.fits?(owed, invoice, transaction),
      do: :certain,
      else: {:uncertain, :score}
  end

  # A transfer without an exchange rate would fail every invoice whose window holds it, so its amount
  # is tried once, before them. One that no invoice's window holds needs no rate.
  defp split_unconvertible(transactions, invoices) do
    windows = invoices |> Enum.map(&Matching.Windowing.date_window/1) |> Enum.reject(&is_nil/1)

    results = Enum.map(transactions, &{&1, convert(&1, windows)})

    {for({transaction, {:ok, _amount}} <- results, do: transaction),
     for({_transaction, {:error, failure}} <- results, do: failure)}
  end

  defp convert(%Transaction{amount: %Money{currency: :PLN} = amount}, _windows), do: {:ok, amount}

  defp convert(%Transaction{amount: amount, booking_date: date} = transaction, windows) do
    if Enum.any?(windows, fn {first, last} ->
         Date.compare(date, first) != :lt and Date.compare(date, last) != :gt
       end),
       do: attempt([transaction], fn -> {:ok, Matching.Windowing.pln_amount(amount, date)} end),
       else: {:ok, amount}
  end

  @doc """
  Runs what a pass does with the given records, so that its failure does not end the pass. An exception or
  an `{:error, _}` is logged and returned under the first record's key, for `pass_result/1` at the
  end of the pass. A lost database connection is raised instead: it says nothing of the record, and
  every other record would fail on it too.
  """
  @spec attempt([struct(), ...], (-> {:ok, value} | {:error, term()})) ::
          {:ok, value} | {:error, failure()}
        when value: term()
  def attempt([%resource{id: id} | _others] = records, fun) do
    with {:error, error} <- rescued(fun) do
      names =
        Enum.map_join(records, " and ", fn %module{id: id} -> "#{inspect(module)} #{id}" end)

      Logger.warning("Automatic matching failed for #{names}: #{ErrorKind.classify(error)}")
      {:error, {{resource, id}, error}}
    end
  end

  # The records with what `fun` returned for each, and those it failed on with their failures.
  defp attempt_each(records, fun) do
    results =
      Enum.map(records, fn record ->
        {record, attempt([record], fn -> {:ok, fun.(record)} end)}
      end)

    {for({record, {:ok, value}} <- results, do: {record, value}),
     for({record, {:error, failure}} <- results, do: {record, failure})}
  end

  defp failures(failed), do: Enum.map(failed, fn {_record, failure} -> failure end)

  defp rescued(fun) do
    with {:error, error} <- fun.() do
      if connection_lost?(error), do: raise(error), else: {:error, error}
    end
  rescue
    error -> if connection_lost?(error), do: reraise(error, __STACKTRACE__), else: {:error, error}
  end

  # `ErrorKind` also reads it from the text, which is all Ash keeps of such an exception. The first
  # query after the server closed the connection gets an SQLSTATE of class 57P0 instead.
  defp connection_lost?(error) do
    is_exception(error) and
      ErrorKind.classify(error) =~
        ~r/DBConnection\.(ConnectionError|OwnershipError)|sqlstate=57P0/
  end

  @doc "The result of a pass: one error that sums up its failures, each record counted once."
  @spec pass_result([failure()]) :: :ok | {:error, PassError.t()}
  def pass_result([]), do: :ok

  def pass_result(failures) do
    counts =
      failures
      |> Enum.uniq_by(fn {key, _error} -> key end)
      |> Enum.frequencies_by(fn {_key, error} -> ErrorKind.classify(error) end)

    {:error, pass_error(counts)}
  end

  @doc """
  One result of several passes. Their errors name no records, so a transfer that failed in two of
  them counts twice.
  """
  @spec combine_results([:ok | {:error, PassError.t()}]) :: :ok | {:error, PassError.t()}
  def combine_results(results) do
    case for {:error, %PassError{counts: counts}} <- results, do: counts do
      [] -> :ok
      counts -> {:error, counts |> Enum.reduce(&add_counts/2) |> pass_error()}
    end
  end

  defp add_counts(counts, total), do: Map.merge(total, counts, fn _kind, a, b -> a + b end)

  defp pass_error(counts),
    do: %PassError{count: counts |> Map.values() |> Enum.sum(), error_kinds: Map.keys(counts), counts: counts}

  @doc """
  The pairs of the given pending invoices, of either kind, that automatic matching may link: certain
  ones without a rival. With them the invoices that have a certain transfer but also a rival, on
  either side, and so wait for a person, and the failures. Every pending invoice can be a rival, except
  those with the `except` keys.

  Of two equal invoices and one payment, or one invoice and two equal payments, nothing tells which
  belong together. A pair that something contradicts, such as another number in the title, a person's
  refusal or another seller's account, is not certain, so it is no rival either.

  Of an invoice that fails to be judged nobody knows whether it has a rival pair. So a transfer it
  could be compared with (`Matching.Windowing.comparable?/2`) is linked to no invoice, and a certain
  pair with such a transfer counts as contested.

  Only the transfers certain for the given invoices can have a rival that matters, so the other
  invoices are read only when there are such transfers, and scored only against them.

  Certain here is what the model is sure of. `Matching.OnlyOwed` and `Matching.OnlyFitting` need every
  document of the company, which an import of its history does not have yet.

  A sale whose transfer may be what a seller gives back has a rival too, as in the pass over sales.
  """
  @spec unrivalled_pairs_of([struct()], [Transaction.t()], MapSet.t(invoice_key()), Scope.t()) ::
          {[recommendation()], contested :: MapSet.t(invoice_key()), [failure()]}
  def unrivalled_pairs_of(invoices, transactions, except, scope) do
    {pairs, contested, failures} = unrivalled_pairs_of(invoices, transactions, except, nil, scope)

    of_sales = for {%SalesInvoice{}, transaction, _score} <- pairs, do: transaction
    {refunds, refund_failures} = refund_pairs(SalesInvoice, of_sales, scope)
    {pairs, tied} = without_rivals(pairs, pairs ++ refunds, [])

    {pairs, MapSet.union(contested, tied), failures ++ refund_failures}
  end

  defp unrivalled_pairs_of(invoices, transactions, except, rule, scope) do
    parts =
      invoices
      |> Enum.group_by(& &1.__struct__, & &1.id)
      |> Enum.map(fn {resource, ids} ->
        {own, failed} =
          resource
          |> invoices_to_match(ids, scope)
          |> without_settled(scope)
          |> certain_pairs(transactions, rule, scope)

        except = MapSet.union(except, MapSet.new(ids, &{resource, &1}))
        {others, other_failed} = rivals(resource, own, except, rule, scope)
        {own, others, failed ++ other_failed}
      end)

    own = Enum.flat_map(parts, fn {own, _others, _failed} -> own end)
    others = Enum.flat_map(parts, fn {_own, others, _failed} -> others end)
    failed = Enum.flat_map(parts, fn {_own, _others, failed} -> failed end)
    {pairs, contested} = without_rivals(own, own ++ others, failed)
    {pairs, contested, failures(failed)}
  end

  # The certain pairs of the other invoices with the transfers of these pairs, and the invoices that
  # cannot be judged, each with its failure.
  defp rivals(_resource, [], _except, _rule, _scope), do: {[], []}

  defp rivals(resource, pairs, except, rule, scope) do
    transfers =
      pairs |> Enum.map(fn {_, transaction, _} -> transaction end) |> Enum.uniq_by(& &1.id)

    index = Matching.Windowing.index(transfers)

    {payable, failed} =
      resource
      |> all_invoices_to_match(scope)
      |> Enum.reject(&(invoice_key(&1) in except))
      # Before their amounts are converted, which fails for a currency without a rate.
      |> without_settled(scope)
      # Most of them none of these transfers can pay, so nothing more is read about those.
      |> attempt_each(&(Matching.Windowing.pre_filter_invoice_transactions(&1, index) != []))

    {rivals, new_failed} =
      certain_pairs(for({invoice, true} <- payable, do: invoice), transfers, rule, scope)

    {rivals, failed ++ new_failed}
  end

  # Which of the pairs share neither side with another of the certain ones, and have a transfer that
  # none of the failed invoices could be compared with.
  defp without_rivals(pairs, certain, failed) do
    per_invoice = Enum.frequencies_by(certain, fn {invoice, _, _} -> invoice_key(invoice) end)
    per_transaction = Enum.frequencies_by(certain, fn {_, transaction, _} -> transaction.id end)

    {unrivalled, contested} =
      Enum.split_with(pairs, fn {invoice, transaction, _score} ->
        per_invoice[invoice_key(invoice)] == 1 and per_transaction[transaction.id] == 1 and
          not Enum.any?(failed, fn {failed_invoice, _failure} ->
            Matching.Windowing.comparable?(failed_invoice, transaction)
          end)
      end)

    {unrivalled, MapSet.new(contested, fn {invoice, _, _} -> invoice_key(invoice) end)}
  end

  @doc "The key of an invoice of either kind."
  @spec invoice_key(CostInvoice.t() | SalesInvoice.t()) :: invoice_key()
  def invoice_key(%resource{id: id}), do: {resource, id}

  # Leaves out the invoices paid through a correction. They are of one kind.
  defp without_settled(invoices, scope) do
    settled = settled_through_correction(invoices, scope)
    Enum.reject(invoices, &(&1.id in settled))
  end

  # The pending transfers that pay back exactly what a seller still owes on a cost invoice, as pairs with it
  # (`Matching.Refund`, as the proposals ask), and the failures. To the pass over sales such a pair is
  # one more certain pair: a rival of every other with that transfer. It is never linked, so a transfer
  # that may be a sale's payment or a refund waits for a person, like any other tie. When it cannot be
  # told whether a transfer of that amount is the refund, it may be.
  #
  # No start date is asked for, because this only leaves pairs that would be linked.
  defp refund_pairs(CostInvoice, _transactions, _scope), do: {[], []}

  defp refund_pairs(SalesInvoice, transactions, scope) do
    invoices = Matching.Refund.awaiting(CostInvoice, transactions, scope)
    refusals = Matching.Refusals.load(invoices, scope)

    results =
      for invoice <- invoices,
          owed = Matching.Refund.owed(invoice),
          transaction <- transactions,
          Money.equal?(transaction.amount, owed),
          not Matching.Refusals.refused?(refusals, invoice, transaction) do
        judge = fn -> {:ok, Matching.Refund.pairs([invoice], [transaction]) != []} end
        {{invoice, transaction, :refund}, attempt([invoice, transaction], judge)}
      end

    {for({pair, result} <- results, result != {:ok, false}, do: pair),
     for({_pair, {:error, failure}} <- results, do: failure)}
  end

  # Whether one of the transfers is claimed by a refund, for the explanations of the pass.
  defp judge_refunds(resource, transactions, scope) do
    case refund_pairs(resource, transactions, scope) do
      {[], []} -> :certain
      {_pairs, []} -> {:uncertain, :possible_refund}
      {_pairs, _failures} -> {:uncertain, :failed}
    end
  end

  # One index of the transactions serves all the invoices, none of them paid through a correction.
  # Returns the invoices that cannot be judged too, each with its failure.
  defp certain_pairs([], _transactions, _rule, _scope), do: {[], []}

  defp certain_pairs(invoices, transactions, rule, scope) do
    # Read after the pending records, so an undo that freed one of them is already among these.
    judge_by_history = judge_by_history(invoices, scope)
    index = Matching.Windowing.index(transactions)

    {pairs, failed} =
      attempt_each(invoices, fn invoice ->
        for {transaction, score} <- scored_transactions(invoice, index),
            judge(invoice, transaction, score, rule, judge_by_history) == :certain,
            do: {invoice, transaction, score}
      end)

    {Enum.flat_map(pairs, fn {_invoice, pairs} -> pairs end), failed}
  end

  # What no pair explains on its own: several transfers for one invoice, one for several invoices
  # (`Matching.JointPayment`), and how the pairs of such a group are judged by history. The invoices are
  # of one kind and all of its pending ones, without those paid through a correction.
  defp joint_payments(invoices, transactions, _scope) when invoices == [] or transactions == [], do: no_joint_payments()

  defp joint_payments([%resource{} | _] = invoices, transactions, scope) do
    history = joint_payment_history(resource, scope)

    # A set is certain only when all invoices are here, and an import of history is still bringing them.
    if Enum.any?(history, & &1.awaiting_history_reconciliation) do
      no_joint_payments()
    else
      %{
        joint:
          Matching.JointPayment.new(
            invoices,
            transactions,
            history,
            other_open_documents(resource, scope)
          ),
        judge_by_history: judge_by_history(invoices, scope)
      }
    end
  end

  defp no_joint_payments,
    do: %{joint: Matching.JointPayment.new([], [], [], []), judge_by_history: fn _invoice, _transaction -> :certain end}

  # What a payment may be for, though the pass links nothing to it: a cost without a due date, which
  # `all_invoices_to_match/2` asks for, and of sales the pro formas and every other document that still asks
  # for money, such as an advance invoice or a draft.
  defp other_open_documents(CostInvoice, scope) do
    query = Ash.Query.filter(payable_cost_invoices(), is_nil(due_date))

    %{reconciliation: :pending, merge_corrections: true}
    |> Invoicing.list_cost_invoices!(
      query: query,
      load: [:effective_amount, :unpaid_rest],
      scope: scope
    )
    |> without_settled(scope)
  end

  defp other_open_documents(SalesInvoice, scope) do
    documents =
      SalesInvoice
      |> Ash.Query.filter(effective_amount_due[:amount] > 0)
      |> sales_documents(scope)
      |> without_settled(scope)

    documents ++ Matching.OnlyOwed.pro_formas(scope)
  end

  defp sales_documents(query, scope) do
    Invoicing.list_sales_invoices!(%{reconciliation: :pending},
      query: query,
      load: [:effective_buyer_display_name_label, :effective_amount_due, :outstanding_amount],
      scope: scope
    )
  end

  # Every invoice of one side with whom it was from or for, its dates and who was paid.
  defp joint_payment_history(resource, scope) do
    transactions =
      Ash.Query.select(Transaction, [
        :creditor_name,
        :creditor_account,
        :debtor_name,
        :debtor_account
      ])

    case resource do
      CostInvoice ->
        query =
          Ash.Query.select(CostInvoice, [
            :issue_date,
            :due_date,
            :seller,
            :seller_display_name,
            :seller_nip,
            :awaiting_history_reconciliation
          ])

        Invoicing.list_cost_invoices!(%{merge_corrections: true},
          query: query,
          load: [transactions: transactions],
          scope: scope
        )

      SalesInvoice ->
        query =
          Ash.Query.select(SalesInvoice, [
            :issue_date,
            :due_date,
            :buyer_full_name,
            :buyer_id,
            :awaiting_history_reconciliation
          ])

        Invoicing.list_sales_invoices!(%{submission: :confirmed},
          query: query,
          load: [:effective_buyer_display_name_label, transactions: transactions],
          scope: scope
        )
    end
  end

  # The groups nothing speaks against. A collective transfer that waits for a person has a claim to
  # the invoices it names, so none of them is in such a group.
  defp certain_groups(%{joint: joint, judge_by_history: judge_by_history}, collective, scope) do
    groups =
      joint
      |> Matching.JointPayment.groups()
      |> Enum.filter(
        &Enum.all?(&1, fn {invoice, transaction} ->
          judge_by_history.(invoice, transaction) == :certain
        end)
      )
      |> without_never_invoiced(scope)
      |> without_expected(scope)

    # When one of them cannot be read, any of the invoices may be among those it names.
    case if(groups == [], do: {MapSet.new(), []}, else: named_by_collective(collective, scope)) do
      {named, []} ->
        Enum.reject(groups, fn group -> Enum.any?(group, &(invoice_key(elem(&1, 0)) in named)) end)

      {_named, _failures} ->
        []
    end
  end

  defp without_never_invoiced([], _scope), do: []

  defp without_never_invoiced(groups, scope) do
    never = Matching.NeverInvoiced.load(scope)

    Enum.reject(groups, fn group ->
      transactions = group |> Enum.map(&elem(&1, 1)) |> Enum.uniq_by(& &1.id)
      Matching.NeverInvoiced.group_may_be?(never, transactions)
    end)
  end

  # Of the client, also when a bank took its fee. `Matching.NeverInvoiced` compares only the amounts, of
  # outgoing payments too.
  defp without_expected(groups, scope) do
    Enum.reject(groups, fn
      [{%SalesInvoice{}, _transaction} | _] = group ->
        Matching.OnlyOwed.expected_payment?(group, scope)

      _costs ->
        false
    end)
  end

  @doc "The invoices, settled ones too, that the given collective transfers name, and the failures."
  @spec named_by_collective([Transaction.t()], Scope.t()) ::
          {MapSet.t(invoice_key()), [failure()]}
  def named_by_collective(collective, scope) do
    results =
      for transaction <- collective,
          do: attempt([transaction], fn -> {:ok, CollectivePayment.propose(transaction, scope)} end)

    named =
      for {:ok, {:ok, %{lines: lines}}} <- results,
          line <- lines,
          into: MapSet.new(),
          do: invoice_key(line.invoice)

    {named, for({:error, failure} <- results, do: failure)}
  end

  # Which of the groups share no invoice and no transaction with another one or with one of the pairs.
  defp unrivalled_groups(groups, pairs) do
    claims = Enum.map(groups, &records/1) ++ Enum.map(pairs, &records([&1]))
    per_record = claims |> Enum.concat() |> Enum.frequencies()

    Enum.filter(groups, fn group -> Enum.all?(records(group), &(per_record[&1] == 1)) end)
  end

  # The invoices and the transactions of the pairs, each once.
  defp records(pairs) do
    pairs
    |> Enum.flat_map(&[{:invoice, elem(&1, 0).id}, {:transaction, elem(&1, 1).id}])
    |> Enum.uniq()
  end

  # Judges the pairs of the given invoices by what a person refused and whose account was paid.
  defp judge_by_history(invoices, scope) do
    refusals = Matching.Refusals.load(invoices, scope)
    other_sellers = Matching.OtherSellers.load(invoices, scope)

    fn invoice, transaction ->
      cond do
        Matching.Refusals.refused?(refusals, invoice, transaction) ->
          {:uncertain, :refused}

        Matching.OtherSellers.paid?(other_sellers, invoice, transaction) ->
          {:uncertain, :paid_another_seller}

        true ->
          :certain
      end
    end
  end

  # Everything the pass asks about one candidate. `judge_pair/4` explains the pass with it.
  defp judge(invoice, transaction, score, rule, judge_by_history) do
    with :certain <- judge_by_evidence(rule, invoice, transaction, score),
         do: judge_by_history.(invoice, transaction)
  end

  # A pair the score leaves may still be the only one that fits, unless something contradicts it.
  defp judge_by_evidence(rule, invoice, transaction, score) do
    with {:uncertain, :score} <- Matching.Certainty.judge(invoice, transaction, score),
         :certain <- judge_by_rule(rule, invoice, transaction),
         do: Matching.Certainty.judge_contradictions(invoice, transaction)
  end

  @doc """
  Links the transaction, or several, to the invoices automatically, all or none, if at this moment it is still
  right: the invoices are pending and not paid through a correction, the transaction waits for its
  invoice and was not given back whole, nobody refused a pair, and what the pair was judged by is the
  same: what the bank says of the transaction, and how much each invoice asks for. Otherwise
  `:settled`, and nothing is written. The event log records `match` with each link.

  Every automatic path links through this function, because what it read before may have changed:
  a person or another job works on the same company, and a sync rewrites what the bank sends again.
  The transaction and the invoices are given as they were judged, the cost ones with
  `:effective_amount` and `:unpaid_rest`, and the sales ones with `:outstanding_amount`.

  Options:

    * `:links` - the links to make, when their amounts are known, as
      `Invoicing.connect_transaction_to_invoices/4` takes them; by default
      `Changes.AssignTransferAmounts` works each amount out.
    * `:transaction` - with `:matchable` the transaction may already pay another invoice or be
      skipped (`invoice_matchable?`).
    * `:still?` - asked last, under the lock, with the list of the transactions read there: whether
      what else the pair was judged by still holds.
  """
  @spec link_unsettled(
          Transaction.t() | [Transaction.t(), ...],
          [struct()],
          map(),
          Scope.t(),
          keyword()
        ) ::
          {:ok, :linked | :settled} | {:error, term()}
  def link_unsettled(transactions, invoices, match, scope, opts \\ []) do
    transactions = List.wrap(transactions)
    refs = Enum.map(invoices, &invoice_ref/1)
    links = Keyword.get(opts, :links, refs)
    accepted = Keyword.get(opts, :transaction, :pending)
    still? = Keyword.get(opts, :still?, fn _transactions -> true end)

    Ash.transact(
      [Transaction, CostInvoice, SalesInvoice],
      fn ->
        # A statement that waited for a lock reads the locked row again, but still sees the links of
        # that row as they were before the wait, so the state is read in later statements. A link a
        # person is just making holds the invoice's row through its foreign key, so this waits for it.
        with :ok <-
               Invoicing.lock_for_linking(
                 Enum.map(transactions, & &1.id),
                 refs ++ correction_refs(refs, scope),
                 scope
               ) do
          if unsettled?(transactions, invoices, accepted, still?, scope) do
            connect_all(transactions, links, scope, match)
          else
            :settled
          end
        end
      end,
      tenant: scope.tenant
    )
  end

  defp connect_all(transactions, links, scope, match) do
    Enum.reduce_while(transactions, :linked, fn transaction, :linked ->
      case Invoicing.connect_transaction_to_invoices(transaction.id, links, scope, match) do
        {:ok, _invoices} -> {:cont, :linked}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp auto_match(prediction_score), do: %{confidence_score: prediction_score, source: :auto_match}

  defp invoice_ref(%CostInvoice{id: id}), do: {:cost, id}
  defp invoice_ref(%SalesInvoice{id: id}), do: {:sales, id}

  # Locked too, because a payment linked to a correction settles the invoice.
  defp correction_refs(refs, scope) do
    for invoice <- list_invoices(refs, [load: :correction_invoices], [load: :corrections], scope),
        correction <- corrections(invoice),
        do: invoice_ref(correction)
  end

  defp corrections(%CostInvoice{correction_invoices: corrections}), do: corrections
  defp corrections(%SalesInvoice{corrections: corrections}), do: corrections

  defp unsettled?(judged, judged_invoices, accepted, still?, scope) do
    transactions =
      Finances.list_transactions!(%{ids: Enum.map(judged, & &1.id)},
        load: [
          :reconciliation_status,
          :invoice_matchable?,
          :unassigned_amount,
          :sales_invoices_join_assoc,
          :cost_invoices_join_assoc,
          cost_invoices: [:effective_amount_due]
        ],
        scope: scope
      )

    judged = Map.new(judged, &{&1.id, &1})

    length(transactions) == map_size(judged) and
      Enum.all?(transactions, fn transaction ->
        takes_invoice?(transaction, accepted) and as_judged?(transaction, judged[transaction.id])
      end) and invoices_unsettled?(judged_invoices, transactions, scope) and still?.(transactions)
  end

  defp invoices_unsettled?(judged, transactions, scope) do
    invoices =
      judged
      |> Enum.map(&invoice_ref/1)
      |> list_invoices(
        [load: [:reconciliation_status, :effective_amount, :unpaid_rest]],
        [load: [:reconciliation_status, :outstanding_amount]],
        scope
      )

    judged = Map.new(judged, &{invoice_key(&1), &1})

    # Read last, so an undo that made an invoice pending again is already among these.
    refusals = Matching.Refusals.load(invoices, scope)

    length(invoices) == map_size(judged) and
      Enum.empty?(settled_through_correction(invoices, scope)) and
      Enum.all?(invoices, fn invoice ->
        invoice.reconciliation_status == :pending and
          as_judged?(invoice, judged[invoice_key(invoice)]) and
          not Enum.any?(transactions, &Matching.Refusals.refused?(refusals, invoice, &1))
      end)
  end

  # Whether a record read again still says what the pair was judged by. A sync may have rewritten the
  # transaction, a correction may have changed what the invoice asks for, and a part payment leaves a
  # invoice pending with less to pay.
  defp as_judged?(%Transaction{} = now, %Transaction{} = judged),
    do:
      Money.equal?(now.amount, judged.amount) and
        Map.take(now, @judged_transaction_fields) == Map.take(judged, @judged_transaction_fields)

  defp as_judged?(%CostInvoice{} = now, %CostInvoice{} = judged),
    do: Money.equal?(Matching.ParametrizedResult.invoice_amount(now), Matching.ParametrizedResult.invoice_amount(judged))

  defp as_judged?(%SalesInvoice{outstanding_amount: now}, %SalesInvoice{outstanding_amount: judged}),
    do: Money.equal?(now, judged)

  defp takes_invoice?(transaction, :pending),
    do: transaction.reconciliation_status == :pending and not given_back?(transaction)

  # An outgoing transfer pays no costs above its own amount.
  defp takes_invoice?(transaction, :matchable) do
    left = AssignTransferAmounts.cost_left(transaction)
    transaction.invoice_matchable? and (left == nil or Money.positive?(left))
  end

  defp list_invoices(refs, cost_opts, sales_opts, scope) do
    costs = for {:cost, id} <- refs, do: id
    sales = for {:sales, id} <- refs, do: id

    Invoicing.list_cost_invoices!(%{ids: costs}, [scope: scope] ++ cost_opts) ++
      Invoicing.list_sales_invoices!(%{ids: sales}, [scope: scope] ++ sales_opts)
  end

  # For the sales side. A transfer given back whole pays nothing, so it is no rival of another either.
  defp list_transactions_to_match(scope),
    do: scope |> list_pending_transactions([:unassigned_amount]) |> Enum.reject(&given_back?/1)

  # A pending transfer pays no invoice, so only refunds can have left nothing of an incoming one.
  defp given_back?(%Transaction{amount: amount, unassigned_amount: left}),
    do: Money.positive?(amount) and not Money.positive?(left)

  @doc "Every transaction that waits for its invoice."
  @spec list_pending_transactions(Scope.t(), [atom()]) :: [Transaction.t()]
  def list_pending_transactions(scope, load \\ []) do
    Finances.list_transactions!(
      %{date_from: ~D[2000-01-01], date_to: ~D[2100-12-30], reconciliation: :pending},
      # Equally scored transactions keep this order.
      query: [sort: [id: :asc]],
      scope: scope,
      load: load
    )
  end

  @doc """
  Scores and sorts transactions, a list or an index of them, by match likelihood against an invoice.
  """
  @spec score_and_sort_transactions(struct(), [struct()] | Matching.Windowing.t()) :: [
          {struct(), float()}
        ]
  def score_and_sort_transactions(invoice, transactions) do
    invoice
    |> scored_transactions(transactions)
    |> sort_by_score()
  end

  defp sort_by_score(scored),
    do: Enum.sort_by(scored, fn {transaction, prediction_score} -> {-prediction_score, transaction.id} end)

  defp scored_transactions(invoice, source) do
    invoice
    |> Matching.Windowing.pre_filter_invoice_transactions(source)
    |> score(invoice)
  end

  defp score(transactions, invoice) do
    Enum.map(transactions, fn transaction ->
      prediction_score =
        invoice
        |> Matching.ParametrizedResult.generate_parametrized_result(transaction)
        |> Matching.RegressionPredictor.score()

      {transaction, prediction_score}
    end)
  end
end
