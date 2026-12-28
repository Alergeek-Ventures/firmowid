defmodule Firmowid.Invoicing.InvoiceMatching do
  @moduledoc """
  Invoice-transaction matching orchestration.

  Handles automatic and manual matching of invoices (sales and cost)
  to bank transactions. Uses the ML-based scoring from
  `Firmowid.Invoicing.Matching` sub-modules for prediction.
  """

  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CollectivePayment
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query
  require Logger

  @type recommendation :: {invoice :: struct(), Transaction.t(), score :: float()}

  @typedoc "Names an invoice among both kinds: nothing keeps a cost and a sales invoice from sharing an id."
  @type invoice_key :: {CostInvoice | SalesInvoice, Ash.UUID.t()}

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
  using the ML regression predictor. A cost invoice the seller refunds has none, as
  in `payable_cost_invoices/0`, and neither has a sales invoice with nothing left to receive,
  as in `payable_sales_invoices/0`.
  """
  @spec get_potential_transactions_for_invoice(struct(), Scope.t()) :: [{struct(), float()}]
  def get_potential_transactions_for_invoice(%CostInvoice{effective_amount: %Money{} = amount} = invoice, scope) do
    if Money.positive?(amount), do: [], else: potential_transactions(invoice, scope)
  end

  def get_potential_transactions_for_invoice(%SalesInvoice{effective_amount_due: %Money{} = amount} = invoice, scope) do
    if Money.positive?(amount), do: potential_transactions(invoice, scope), else: []
  end

  def get_potential_transactions_for_invoice(invoice, scope), do: potential_transactions(invoice, scope)

  defp potential_transactions(invoice, scope) do
    case Matching.Windowing.date_window(invoice) do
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

        attached_transactions = Map.get(invoice, :transactions, [])

        # Combine and deduplicate by transaction id
        all_transactions = Enum.uniq_by(unmatched_transactions ++ attached_transactions, & &1.id)

        score_and_sort_transactions(invoice, all_transactions)
    end
  end

  @doc "Returns unresolved invoices using the same candidate window and scores as invoice-to-transaction suggestions."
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
              {_transaction, score} <- score_and_sort_transactions(invoice, [transaction]) do
            {invoice, score}
          end

        # Equally scored invoices keep the order of the read: the newest issue date first, then the id.
        Enum.sort_by(suggestions, fn {_invoice, score} -> score end, :desc)

      [] ->
        []
    end
  end

  @doc "The client's invoice an overpaid transfer may pay next: of those waiting for payment, the one due the earliest."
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
        id not in ^ids and outstanding_amount[:amount] > 0 and
          (effective_counterparty_id in ^clients or effective_buyer_display_name_label in ^names)
      )
      |> Ash.Query.sort(effective_due_date: :asc, id: :asc)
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
  # outgoing transfer of the same size for its payment.
  defp payable_cost_invoices, do: Ash.Query.filter(CostInvoice, effective_amount[:amount] <= 0)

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
          load: [:effective_amount, :effective_seller_display_name, :effective_due_date],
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
  (`Matching.Refusals`). `Matching.Pairing` says how they are chosen when several fit.
  """
  @spec recommendations([Transaction.t()], Scope.t(), float()) :: [recommendation()]
  def recommendations(pending_transactions, scope, min_score) do
    cost_invoices =
      Invoicing.list_cost_invoices!(%{reconciliation: :pending, merge_corrections: true},
        query: payable_cost_invoices(),
        load: [
          :effective_amount,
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
    refusals = Matching.Refusals.load(invoices, scope)

    recommendations_for(
      invoices,
      pending_transactions,
      &Matching.Refusals.refused?(refusals, &1, &2),
      min_score
    )
  end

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
  Auto-matches all unmatched cost invoices for an organization.
  """
  @spec match_cost_invoices(Scope.t()) :: :ok
  def match_cost_invoices(scope) do
    payable_cost_invoices()
    |> cost_invoices_to_match(scope)
    |> match_invoices(list_pending_transactions(scope), scope)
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
      load: [:effective_amount],
      scope: scope
    )
  end

  @doc """
  Links a cost invoice uploaded on a transaction's page to that transaction
  when they score above 90%. Otherwise the invoice stays pending, among the
  transaction's suggestions when it falls within their window. So does a pair with a
  contradiction whoever uploaded the file should see: the title names another invoice, the
  transfer went to another seller's account or a person refused the pair.
  """
  @spec match_cost_invoice_to_transaction(Ash.UUID.t(), Ash.UUID.t(), Scope.t()) :: :ok
  def match_cost_invoice_to_transaction(cost_invoice_id, transaction_id, scope) do
    # Automatic matching may have linked the invoice elsewhere already, and the
    # transaction may have stopped taking invoices (a salary, say) meanwhile.
    invoices =
      Invoicing.list_cost_invoices!(%{ids: [cost_invoice_id], reconciliation: :pending},
        query: payable_cost_invoices(),
        load: [:effective_amount],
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
      {:ok, _result} =
        link_unsettled(transaction, [invoice], auto_match(prediction_score), scope, transaction: :matchable)
    end

    :ok
  end

  @doc """
  Settles the pending transfers whose titles name several invoices. Returns them all, settled or
  not, and the other pending transactions.

  Such a transfer pays the invoices its title names, not the one that looks most like it, so the
  model must never get it. It is settled when it pays them all in full or the payer split it in
  KSeF, unless a person refused one of those pairs or one of the invoices is paid through its
  correction; else it waits for a person.
  """
  @spec settle_collective_payments(Scope.t()) :: {[Transaction.t()], [Transaction.t()]}
  def settle_collective_payments(scope) do
    {collective, others} =
      scope |> list_pending_transactions() |> CollectivePayment.split(scope)

    CollectivePayment.fetch(collective, scope)
    Enum.each(collective, &settle_collective_payment(&1, scope))
    {collective, others}
  end

  defp settle_collective_payment(transaction, scope) do
    with {:ok, proposal} <- CollectivePayment.propose(transaction, scope),
         true <- settles_itself?(proposal, transaction),
         invoices = Enum.map(proposal.lines, & &1.invoice),
         true <- Enum.empty?(settled_through_correction(invoices, scope)),
         refusals = Matching.Refusals.load(invoices, scope),
         false <- Enum.any?(invoices, &Matching.Refusals.refused?(refusals, &1, transaction)) do
      {:ok, _result} =
        link_unsettled(transaction, invoices, %{source: :collective_identifier}, scope,
          links: CollectivePayment.certain_links(proposal)
        )
    end
  end

  defp settles_itself?(proposal, transaction) do
    CollectivePayment.exact?(proposal) or
      (CollectivePayment.split_by_payer?(proposal) and
         not Date.before?(transaction.booking_date, @payer_splits_from))
  end

  @doc """
  Auto-matches all unmatched sales invoices for an organization.
  """
  @spec match_sales_invoices(Scope.t()) :: :ok
  def match_sales_invoices(scope) do
    {_collective, transactions} = settle_collective_payments(scope)

    payable_sales_invoices()
    |> sales_invoices_to_match(scope)
    |> match_invoices(transactions, scope)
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
  pair: the first of their rules that leaves it for a person, or `:certain`. Links nothing. The last
  reason is `:rival`: no rule is against the pair, but another pair of its invoice or of its
  transaction is just as certain (`unrivalled_pairs_of/4`).
  """
  @spec judge_pair(CostInvoice | SalesInvoice, Ash.UUID.t(), Ash.UUID.t(), Scope.t()) ::
          Matching.Certainty.judgement()
  def judge_pair(resource, invoice_id, transaction_id, scope) do
    pending = list_pending_transactions(scope)

    {collective, transactions} =
      if resource == SalesInvoice,
        do: CollectivePayment.split(pending, scope),
        else: {[], pending}

    this? = &(&1.id == transaction_id)
    invoices = invoices_to_match(resource, [invoice_id], scope)

    cond do
      Enum.any?(collective, this?) ->
        {:uncertain, :collective_payment}

      not Enum.empty?(settled_through_correction(invoices, scope)) ->
        {:uncertain, :settled_through_correction}

      true ->
        with :certain <- judge_candidate(invoices, Enum.filter(transactions, this?), scope),
             do: judge_rivals(invoices, transactions, scope)
    end
  end

  defp judge_rivals(invoices, transactions, scope) do
    case unrivalled_pairs_of(invoices, transactions, MapSet.new(), scope) do
      {[_unrivalled], _contested} -> :certain
      {[], _contested} -> {:uncertain, :rival}
    end
  end

  # At most one invoice and one transaction.
  defp judge_candidate(invoices, transactions, scope) do
    judge_by_history = judge_by_history(invoices, scope)

    judgements =
      for invoice <- invoices,
          {transaction, score} <- scored_transactions(invoice, transactions),
          do: judge(invoice, transaction, score, judge_by_history)

    List.first(judgements, {:uncertain, :not_a_candidate})
  end

  defp match_invoices(invoices, transactions, scope) do
    {pairs, _contested} = unrivalled_pairs(invoices, transactions, scope)
    Enum.each(pairs, &link_certain(&1, scope))
  end

  # A pair settled, refused or changed since it was judged is left as it is: the next pass judges
  # both sides again.
  defp link_certain({invoice, transaction, prediction_score}, scope) do
    case link_unsettled(transaction, [invoice], auto_match(prediction_score), scope) do
      {:ok, :linked} ->
        Logger.info("Matched invoice #{invoice.id} with transaction #{transaction.id} (score #{prediction_score})")

      {:ok, :settled} ->
        :ok

      {:error, error} ->
        raise error
    end
  end

  # The invoices are of one kind and all of its pending ones.
  defp unrivalled_pairs(invoices, transactions, scope) do
    certain = invoices |> without_settled(scope) |> certain_pairs(transactions, scope)
    without_rivals(certain, certain)
  end

  @doc """
  The pairs of the given pending invoices, of either kind, that automatic matching may link: certain
  ones without a rival. With them the invoices that have a certain transfer but also a rival, on
  either side, and so wait for a person. Every pending invoice can be a rival, except those with the
  `except` keys.

  Of two equal invoices and one payment, or one invoice and two equal payments, nothing tells which
  belong together. A pair that something contradicts, such as another number in the title, a person's
  refusal or another seller's account, is not certain, so it is no rival either.

  Only the transfers certain for the given invoices can have a rival that matters, so the other
  invoices are read only when there are such transfers, and scored only against them.
  """
  @spec unrivalled_pairs_of([struct()], [Transaction.t()], MapSet.t(invoice_key()), Scope.t()) ::
          {[recommendation()], contested :: MapSet.t(invoice_key())}
  def unrivalled_pairs_of(invoices, transactions, except, scope) do
    {own, others} =
      invoices
      |> Enum.group_by(& &1.__struct__, & &1.id)
      |> Enum.map(fn {resource, ids} ->
        own =
          resource
          |> invoices_to_match(ids, scope)
          |> without_settled(scope)
          |> certain_pairs(transactions, scope)

        except = MapSet.union(except, MapSet.new(ids, &{resource, &1}))
        {own, rivals(resource, own, except, scope)}
      end)
      |> Enum.unzip()

    own = Enum.concat(own)
    without_rivals(own, own ++ Enum.concat(others))
  end

  # The certain pairs of the other invoices with the transfers of these pairs.
  defp rivals(_resource, [], _except, _scope), do: []

  defp rivals(resource, pairs, except, scope) do
    transfers =
      pairs |> Enum.map(fn {_, transaction, _} -> transaction end) |> Enum.uniq_by(& &1.id)

    index = Matching.Windowing.index(transfers)

    resource
    |> all_invoices_to_match(scope)
    |> Enum.reject(&(invoice_key(&1) in except))
    # Before their amounts are converted, which fails for a currency without a rate.
    |> without_settled(scope)
    # Most of them none of these transfers can pay, so nothing more is read about those.
    |> Enum.filter(&(Matching.Windowing.pre_filter_invoice_transactions(&1, index) != []))
    |> certain_pairs(transfers, scope)
  end

  # Which of the pairs share neither side with another of the certain ones.
  defp without_rivals(pairs, certain) do
    per_invoice = Enum.frequencies_by(certain, fn {invoice, _, _} -> invoice_key(invoice) end)
    per_transaction = Enum.frequencies_by(certain, fn {_, transaction, _} -> transaction.id end)

    {unrivalled, contested} =
      Enum.split_with(pairs, fn {invoice, transaction, _score} ->
        per_invoice[invoice_key(invoice)] == 1 and per_transaction[transaction.id] == 1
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

  # One index of the transactions serves all the invoices, none of them paid through a correction.
  defp certain_pairs([], _transactions, _scope), do: []

  defp certain_pairs(invoices, transactions, scope) do
    # Read after the pending records, so an undo that freed one of them is already among these.
    judge_by_history = judge_by_history(invoices, scope)
    index = Matching.Windowing.index(transactions)

    for invoice <- invoices,
        {transaction, score} <- scored_transactions(invoice, index),
        judge(invoice, transaction, score, judge_by_history) == :certain,
        do: {invoice, transaction, score}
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
  defp judge(invoice, transaction, score, judge_by_history) do
    with :certain <- Matching.Certainty.judge(invoice, transaction, score),
         do: judge_by_history.(invoice, transaction)
  end

  @doc """
  Links the transaction to the invoices automatically, all or none, if at this moment it is still
  right: the invoices are pending and not paid through a correction, the transaction waits for its
  invoice, nobody refused a pair, and what the pair was judged by is the same: what the bank says of
  the transaction, and how much each invoice asks for. Otherwise `:settled`, and nothing is written. The event log records `match` with each link.

  Every automatic path links through this function, because what it read before may have changed:
  a person or another job works on the same company, and a sync rewrites what the bank sends again.
  The transaction and the invoices are given as they were judged, the cost ones with
  `:effective_amount` and the sales ones with `:outstanding_amount`.

  Options:

    * `:links` - the links to make, when the payer stated amounts, as
      `Invoicing.connect_transaction_to_invoices/4` takes them; by default each invoice without one.
    * `:transaction` - with `:matchable` the transaction may already pay another invoice or be
      skipped (`invoice_matchable?`).
  """
  @spec link_unsettled(Transaction.t(), [struct()], map(), Scope.t(), keyword()) ::
          {:ok, :linked | :settled} | {:error, term()}
  def link_unsettled(transaction, invoices, match, scope, opts \\ []) do
    refs = Enum.map(invoices, &invoice_ref/1)
    links = Keyword.get(opts, :links, refs)
    accepted = Keyword.get(opts, :transaction, :pending)

    Ash.transact(
      [Transaction, CostInvoice, SalesInvoice],
      fn ->
        # A statement that waited for a lock reads the locked row again, but still sees the links of
        # that row as they were before the wait, so the state is read in later statements. A link a
        # person is just making holds the invoice's row through its foreign key, so this waits for it.
        with :ok <-
               Invoicing.lock_for_linking(
                 transaction.id,
                 refs ++ correction_refs(refs, scope),
                 scope
               ) do
          if unsettled?(transaction, invoices, accepted, scope) do
            with {:ok, _invoices} <-
                   Invoicing.connect_transaction_to_invoices(transaction.id, links, scope, match),
                 do: :linked
          else
            :settled
          end
        end
      end,
      tenant: scope.tenant
    )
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

  defp unsettled?(judged_transaction, judged_invoices, accepted, scope) do
    case Finances.list_transactions!(%{ids: [judged_transaction.id]},
           load: [:reconciliation_status, :invoice_matchable?],
           scope: scope
         ) do
      [transaction] ->
        takes_invoice?(transaction, accepted) and as_judged?(transaction, judged_transaction) and
          invoices_unsettled?(judged_invoices, transaction, scope)

      [] ->
        false
    end
  end

  defp invoices_unsettled?(judged, transaction, scope) do
    invoices =
      judged
      |> Enum.map(&invoice_ref/1)
      |> list_invoices(
        [load: [:reconciliation_status, :effective_amount]],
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
          not Matching.Refusals.refused?(refusals, invoice, transaction)
      end)
  end

  # Whether a record read again still says what the pair was judged by. A sync may have rewritten the
  # transaction, a correction may have changed what the invoice asks for, and a part payment leaves a
  # sales invoice pending with less to pay.
  defp as_judged?(%Transaction{} = now, %Transaction{} = judged),
    do:
      Money.equal?(now.amount, judged.amount) and
        Map.take(now, @judged_transaction_fields) == Map.take(judged, @judged_transaction_fields)

  defp as_judged?(%CostInvoice{effective_amount: now}, %CostInvoice{effective_amount: judged}),
    do: Money.equal?(now, judged)

  defp as_judged?(%SalesInvoice{outstanding_amount: now}, %SalesInvoice{outstanding_amount: judged}),
    do: Money.equal?(now, judged)

  defp takes_invoice?(transaction, :pending), do: transaction.reconciliation_status == :pending
  defp takes_invoice?(transaction, :matchable), do: transaction.invoice_matchable?

  defp list_invoices(refs, cost_opts, sales_opts, scope) do
    costs = for {:cost, id} <- refs, do: id
    sales = for {:sales, id} <- refs, do: id

    Invoicing.list_cost_invoices!(%{ids: costs}, [scope: scope] ++ cost_opts) ++
      Invoicing.list_sales_invoices!(%{ids: sales}, [scope: scope] ++ sales_opts)
  end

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
  Scores and sorts transactions by match likelihood against an invoice.
  """
  @spec score_and_sort_transactions(struct(), [struct()]) :: [{struct(), float()}]
  def score_and_sort_transactions(invoice, transactions) do
    invoice
    |> scored_transactions(transactions)
    |> Enum.sort_by(fn {transaction, prediction_score} -> {-prediction_score, transaction.id} end)
  end

  defp scored_transactions(invoice, source) do
    invoice
    |> Matching.Windowing.pre_filter_invoice_transactions(source)
    |> Enum.map(fn transaction ->
      prediction_score =
        invoice
        |> Matching.ParametrizedResult.generate_parametrized_result(transaction)
        |> Matching.RegressionPredictor.score()

      {transaction, prediction_score}
    end)
  end
end
