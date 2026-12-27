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
  alias Firmowid.Invoicing.ProFormaInvoice.Document
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CollectivePayment
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query
  require Logger

  @type recommendation :: {invoice :: struct(), Transaction.t(), score :: float()}

  # Whoever uploads an invoice on a transaction's page says which payment it
  # belongs to, so that pair needs far less certainty than automatic matching.
  @uploaded_invoice_link_threshold 0.9

  # What `settle_only_fitting/3` does with its pairs: `:record` only writes them down, so that what
  # people do with them later tells how often it is right, `:link` links them.
  @only_fitting_action :record

  # Only pairs from this day on, so that switching it on never settles the past.
  @only_fitting_since ~D[2027-01-01]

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
  using the ML regression predictor.
  """
  @spec get_potential_transactions_for_invoice(struct(), Scope.t()) :: [{struct(), float()}]
  def get_potential_transactions_for_invoice(invoice, scope) do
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

        Enum.sort_by(suggestions, fn {_invoice, score} -> score end, :desc)

      [] ->
        []
    end
  end

  defp pending_invoices_for_transaction(transaction, scope) do
    case Decimal.compare(Money.to_decimal(transaction.amount), Decimal.new(0)) do
      :lt ->
        Invoicing.list_cost_invoices!(%{reconciliation: :pending, merge_corrections: true},
          load: [:effective_amount, :effective_seller_display_name, :effective_due_date],
          scope: scope
        )

      :gt ->
        Invoicing.list_sales_invoices!(
          %{reconciliation: :pending, submission: :confirmed},
          query: Ash.Query.filter(SalesInvoice, do: SalesInvoice.payable_filter()),
          load: [
            :effective_amount_due,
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
  Pending invoices of both sides with the pending transaction that fits each best, when it
  scores at least `min_score`, best first. A transaction is recommended for the one invoice it
  fits best, leaving out the pairs a person refused (`Matching.Refusals`).
  """
  @spec recommendations([Transaction.t()], Scope.t(), float()) :: [recommendation()]
  def recommendations(pending_transactions, scope, min_score) do
    cost_invoices =
      Invoicing.list_cost_invoices!(%{reconciliation: :pending, merge_corrections: true},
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
        query: Ash.Query.filter(SalesInvoice, do: SalesInvoice.payable_filter()),
        load: [:effective_buyer_display_name_label, :effective_amount_due, :effective_due_date],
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

    invoices
    |> Enum.flat_map(fn invoice ->
      best =
        invoice
        |> scored_transactions(transaction_index)
        |> Enum.reject(fn {transaction, score} ->
          score < min_score or refused?.(invoice, transaction)
        end)
        |> Enum.max_by(fn {_transaction, score} -> score end, fn -> nil end)

      case best do
        {transaction, score} -> [{invoice, transaction, score}]
        nil -> []
      end
    end)
    |> Enum.sort_by(fn {invoice, _transaction, score} -> {-score, invoice.id} end)
    |> Enum.uniq_by(fn {_invoice, transaction, _score} -> transaction.id end)
  end

  @doc """
  Auto-matches all unmatched cost invoices for an organization.
  """
  @spec match_cost_invoices(Scope.t()) :: :ok
  def match_cost_invoices(scope) do
    scope
    |> list_pending_cost_invoices()
    |> match_invoices(
      list_pending_transactions(scope),
      &Invoicing.connect_cost_invoice_transactions_auto_match!/4,
      scope
    )
  end

  defp list_pending_cost_invoices(scope, filters \\ %{}) do
    Invoicing.list_cost_invoices!(
      Map.merge(filters, %{
        date_from: ~D[1970-01-01],
        date_to: ~D[2100-01-01],
        date_field: :due_date,
        reconciliation: :pending,
        merge_corrections: true
      }),
      load: [:effective_amount],
      scope: scope
    )
  end

  @doc """
  Links a cost invoice uploaded on a transaction's page to that transaction
  when they score above 90%. Otherwise the invoice stays pending, among the
  transaction's suggestions when it falls within their window.
  """
  @spec match_cost_invoice_to_transaction(Ash.UUID.t(), Ash.UUID.t(), Scope.t()) :: :ok
  def match_cost_invoice_to_transaction(cost_invoice_id, transaction_id, scope) do
    # Automatic matching may have linked the invoice elsewhere already, and the
    # transaction may have stopped taking invoices (a salary, say) meanwhile.
    invoices =
      Invoicing.list_cost_invoices!(%{ids: [cost_invoice_id], reconciliation: :pending},
        load: [:effective_amount],
        scope: scope
      )

    transactions =
      %{ids: [transaction_id]}
      |> Finances.list_transactions!(load: [:amount, :invoice_matchable?], scope: scope)
      |> Enum.filter(& &1.invoice_matchable?)

    with [invoice] <- invoices,
         [{transaction, prediction_score}]
         when prediction_score > @uploaded_invoice_link_threshold <-
           score_and_sort_transactions(invoice, transactions) do
      Invoicing.connect_cost_invoice_transactions_auto_match!(
        invoice,
        [transaction.id],
        prediction_score,
        scope
      )
    end

    :ok
  end

  @doc """
  Settles the pending transfers whose titles name several invoices. Returns them all, settled or
  not, and the other pending transactions.

  Such a transfer pays the invoices its title names, not the one that looks most like it, so the
  model must never get it. It is settled when it pays them all in full, unless a person refused
  one of those pairs; else it waits for a person.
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
         true <- CollectivePayment.exact?(proposal),
         invoices = Enum.map(proposal.lines, & &1.invoice),
         refusals = Matching.Refusals.load(invoices, scope),
         false <- Enum.any?(invoices, &Matching.Refusals.refused?(refusals, &1, transaction)) do
      {:ok, _invoices} =
        Invoicing.connect_transaction_to_invoices(
          transaction.id,
          Enum.map(invoices, &{:sales, &1.id}),
          scope,
          %{source: :collective_identifier}
        )
    end
  end

  @doc """
  Auto-matches all unmatched sales invoices for an organization.
  """
  @spec match_sales_invoices(Scope.t()) :: :ok
  def match_sales_invoices(scope) do
    {_collective, transactions} = settle_collective_payments(scope)

    scope
    |> list_pending_sales_invoices()
    |> match_invoices(
      transactions,
      &Invoicing.connect_sales_invoice_transactions_auto_match!/4,
      scope
    )
  end

  defp list_pending_sales_invoices(scope, filters \\ %{}) do
    Invoicing.list_sales_invoices!(
      Map.merge(filters, %{
        reconciliation: :pending,
        submission: :confirmed,
        date_field: :due_date
      }),
      query: Ash.Query.filter(SalesInvoice, do: SalesInvoice.payable_filter()),
      load: [:effective_buyer_display_name_label, :effective_amount_due],
      scope: scope
    )
  end

  @doc """
  Finds the likely pairs nothing else fits (`Matching.OnlyFitting`), booked and added on `since` or
  later, and links them or only records them (`Firmowid.Invoicing.OnlyFittingPair`). Runs apart from
  `match_cost_invoices/1` and `match_sales_invoices/1`, on what they left, so its failure costs only
  these pairs.
  """
  @spec settle_only_fitting(Scope.t(), :link | :record, Date.t()) :: :ok
  def settle_only_fitting(scope, action \\ @only_fitting_action, since \\ @only_fitting_since) do
    transactions = list_pending_transactions(scope)
    {collective, _others} = CollectivePayment.split(transactions, scope)
    pro_formas = list_pro_formas(scope)

    pairs =
      only_fitting(list_pending_cost_invoices(scope), [], transactions, collective, since, scope) ++
        only_fitting(
          list_pending_sales_invoices(scope),
          pro_formas,
          transactions,
          collective,
          since,
          scope
        )

    Enum.each(pairs, &settle_pair(action, &1, since, scope))
  end

  defp list_pro_formas(scope) do
    %{}
    |> Invoicing.list_pro_formas!(load: [:buyer_display_name_label], scope: scope)
    |> Enum.map(&Document.for_matching/1)
  end

  defp only_fitting(invoices, pro_formas, transactions, collective, since, scope) do
    refusals = Matching.Refusals.load(invoices, scope)
    other_sellers = Matching.OtherSellers.load(invoices, scope)
    index = Matching.Windowing.index(transactions)
    waiting_pro_formas = Enum.filter(pro_formas, &(&1.reconciliation_status == :pending))

    pairs =
      for invoice <- invoices ++ waiting_pro_formas,
          {transaction, score} <- scored_transactions(invoice, index),
          Matching.OnlyFitting.could_fit?(invoice, transaction, score),
          do: {invoice, transaction, score}

    # Dropped only now: until then such a pair competes, or refusing one of two would link the other.
    pairs
    |> Matching.OnlyFitting.choose(since)
    |> Enum.reject(fn {invoice, transaction, _score} ->
      transaction in collective or
        Matching.Refusals.refused?(refusals, invoice, transaction) or
        Matching.OtherSellers.maybe_paid?(other_sellers, invoice, transaction)
    end)
    |> without_doubts(pro_formas, scope)
  end

  defp without_doubts([], _pro_formas, _scope), do: []

  defp without_doubts([{%module{}, _transaction, _score} | _] = pairs, pro_formas, scope) do
    booked = Matching.OnlyFitting.booking_dates(pairs)

    transactions =
      Finances.list_transactions!(%{date_from: booked.first, date_to: booked.last},
        load: [:amount],
        scope: scope
      )

    pairs
    |> Matching.OnlyFitting.without_twin_payments(transactions)
    |> Matching.OnlyFitting.without_other_documents(list_documents(module, scope) ++ pro_formas)
  end

  # The documents `Matching.OnlyFitting.without_other_documents/2` compares with. All of them, as an
  # old one may be paid in part.
  defp list_documents(CostInvoice, scope) do
    Invoicing.list_cost_invoices!(%{merge_corrections: true},
      load:
        [
          :effective_amount,
          :reconciliation_status,
          transactions: [:amount]
        ] ++ Matching.CounterpartyIdentity.load(CostInvoice),
      scope: scope
    )
  end

  defp list_documents(SalesInvoice, scope) do
    Invoicing.list_sales_invoices!(%{},
      load:
        [
          :effective_amount_due,
          :amount_due,
          :reconciliation_status,
          transactions: [:amount]
        ] ++ Matching.CounterpartyIdentity.load(SalesInvoice),
      scope: scope
    )
  end

  defp settle_pair(:record, {invoice, transaction, score}, _since, scope) do
    Invoicing.record_only_fitting_pair!(
      %{
        invoice_kind: kind(invoice),
        invoice_id: invoice.id,
        transaction_id: transaction.id,
        score: score
      },
      scope: scope
    )
  end

  # Either may have been settled, corrected or refused since the pass read them. The locks hold
  # others off until the link is there, and only a read after them sees what was committed before.
  defp settle_pair(:link, {%module{id: invoice_id}, %{id: transaction_id}, score}, since, scope) do
    {:ok, _linked} =
      Ash.transact(
        [Transaction, CostInvoice, SalesInvoice],
        fn ->
          lock = [query: [select: [:id], lock: :for_update], scope: scope]
          Finances.list_transactions!(%{ids: [transaction_id]}, lock)
          lock_invoice(module, invoice_id, lock)

          with [transaction] <-
                 Finances.list_transactions!(%{ids: [transaction_id], reconciliation: :pending},
                   scope: scope
                 ),
               [invoice] <- list_pending(module, invoice_id, scope),
               [_pair] <- Matching.OnlyFitting.choose([{invoice, transaction, score}], since),
               false <-
                 [invoice]
                 |> Matching.Refusals.load(scope)
                 |> Matching.Refusals.refused?(invoice, transaction),
               do: link(invoice, transaction, score, scope)
        end,
        tenant: scope.tenant
      )
  end

  defp lock_invoice(CostInvoice, id, opts), do: Invoicing.list_cost_invoices!(%{ids: [id]}, opts)

  defp lock_invoice(SalesInvoice, id, opts), do: Invoicing.list_sales_invoices!(%{ids: [id]}, opts)

  defp list_pending(CostInvoice, id, scope), do: list_pending_cost_invoices(scope, %{ids: [id]})
  defp list_pending(SalesInvoice, id, scope), do: list_pending_sales_invoices(scope, %{ids: [id]})

  defp link(%CostInvoice{} = invoice, transaction, score, scope),
    do: Invoicing.connect_cost_invoice_transactions_auto_match!(invoice, [transaction.id], score, scope)

  defp link(%SalesInvoice{} = invoice, transaction, score, scope),
    do: Invoicing.connect_sales_invoice_transactions_auto_match!(invoice, [transaction.id], score, scope)

  defp kind(%CostInvoice{}), do: :cost
  defp kind(%SalesInvoice{}), do: :sales

  # One pending index serves a whole organization pass, so its transactions are
  # read once and a taken one is not offered to the invoices that follow.
  defp match_invoices([], _transactions, _connect, _scope), do: :ok

  defp match_invoices(invoices, transactions, connect, scope) do
    # Read after the pending records, so an undo that freed one of them is already among these.
    refusals = Matching.Refusals.load(invoices, scope)
    other_sellers = Matching.OtherSellers.load(invoices, scope)

    left_for_person? = fn invoice, transaction ->
      Matching.Refusals.refused?(refusals, invoice, transaction) or
        Matching.OtherSellers.paid?(other_sellers, invoice, transaction)
    end

    _index =
      Enum.reduce(invoices, Matching.Windowing.index(transactions), fn invoice, index ->
        match_invoice(invoice, index, left_for_person?, connect, scope)
      end)

    :ok
  end

  # Connects the invoice to the best of the candidates that are certain and claims that
  # transaction; without one the index stays as it was.
  defp match_invoice(invoice, index, left_for_person?, connect, scope) do
    case certain_transaction(invoice, index, left_for_person?) do
      {transaction, prediction_score} ->
        connect.(invoice, [transaction.id], prediction_score, scope)

        Logger.info("Matched invoice #{invoice.id} with transaction #{transaction.id} (score #{prediction_score})")

        Matching.Windowing.claim(index, transaction.id)

      nil ->
        index
    end
  end

  @doc "Every transaction that waits for its invoice."
  @spec list_pending_transactions(Scope.t(), [atom()]) :: [Transaction.t()]
  def list_pending_transactions(scope, load \\ []) do
    Finances.list_transactions!(
      %{date_from: ~D[2000-01-01], date_to: ~D[2100-12-30], reconciliation: :pending},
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
    |> Enum.sort_by(fn {_, prediction_score} -> prediction_score end, :desc)
  end

  # The first of equally scored candidates wins, exactly like the stable sort
  # above, so the mass passes need no sort of their own.
  defp certain_transaction(invoice, source, left_for_person?) do
    invoice
    |> scored_transactions(source)
    |> Enum.filter(fn {transaction, prediction_score} ->
      Matching.Certainty.certain?(invoice, transaction, prediction_score) and
        not left_for_person?.(invoice, transaction)
    end)
    |> Enum.max_by(fn {_transaction, prediction_score} -> prediction_score end, fn -> nil end)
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
