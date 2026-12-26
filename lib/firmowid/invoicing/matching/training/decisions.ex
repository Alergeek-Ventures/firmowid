defmodule Firmowid.Invoicing.Matching.Training.Decisions do
  @moduledoc """
  The pairs of an invoice and a transaction that a database already decided about, which is what the
  matching model learns from. Nobody labels anything by hand.

  An invoice linked to one transaction, which pays nothing else, was paid by it and by none of the
  other transactions it could have been linked to. Those are the pending ones of the moment it was
  linked: automatic matching sees no others, and an easier or a harder choice would teach the model
  something else. The transfers of salaries are there however early somebody assigned them, as they
  must never be linked to an invoice. A pair a person refused (`Refusals`) is not a match either.

  The payment was not for the other invoices that waited for one like it. Matching meets those pairs
  when a payment comes before its invoice, so they judge a model and its threshold too. They are
  apart, as `wrong_pairs`: they answer another invoice's question.

  Left out: an invoice paid in parts and a transfer for several invoices, whose amounts do not
  agree, and the links a language model made at a history import, which are guesses too.
  """

  alias Firmowid.Events
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CostInvoiceTransaction
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.Certainty
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Invoicing.Matching.Windowing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceTransaction

  require Ash.Query

  @enforce_keys [:organization_id, :invoice_id, :issued_on, :kind, :pairs]
  defstruct [:organization_id, :invoice_id, :issued_on, :kind, :pairs, wrong_pairs: []]

  @type kind :: :card | :cost | :sales

  @typedoc "`contradicted?` tells that `Certainty` links the pair at no score."
  @type pair :: %{
          invoice_id: Ash.UUID.t(),
          transaction_id: Ash.UUID.t(),
          kind: kind(),
          features: %ParametrizedResult{},
          match?: boolean(),
          contradicted?: boolean()
        }

  @typedoc "One invoice with the transactions it could be linked to."
  @type t :: %__MODULE__{
          organization_id: Ash.UUID.t(),
          invoice_id: Ash.UUID.t(),
          issued_on: Date.t(),
          kind: kind(),
          pairs: [pair()],
          wrong_pairs: [pair()]
        }

  @doc "Whether the decision tells which transaction paid the invoice, not only which did not."
  @spec paid?(t()) :: boolean()
  def paid?(%__MODULE__{pairs: pairs}), do: Enum.any?(pairs, & &1.match?)

  @doc "The decisions about the invoices of one kind, those that only have wrong pairs of it among them."
  @spec of_kind([t()], kind()) :: [t()]
  def of_kind(decisions, kind) do
    for decision <- decisions,
        pairs = if(decision.kind == kind, do: decision.pairs, else: []),
        wrong_pairs = Enum.filter(decision.wrong_pairs, &(&1.kind == kind)),
        pairs != [] or wrong_pairs != [],
        do: %{decision | kind: kind, pairs: pairs, wrong_pairs: wrong_pairs}
  end

  @doc "Reads the decisions of one organization."
  @spec load(Ash.UUID.t()) :: [t()]
  def load(organization_id) do
    scope = InvoiceMatching.matcher_scope(organization_id)
    invoices = invoices(scope)
    links = links(scope)
    transactions = transactions(scope)

    context = %{
      links: Enum.group_by(links, & &1.invoice_id),
      guessed: guessed(invoices, scope),
      invoices_paid: Enum.frequencies_by(links, & &1.transaction_id),
      invoices: invoices,
      # The same ids name an invoice or a transaction, never both.
      linked_at: Map.merge(linked_at(links, :invoice_id), linked_at(links, :transaction_id)),
      refusals: Refusals.load(invoices, scope),
      all_transactions: transactions,
      transactions: Windowing.index(transactions)
    }

    for invoice <- invoices,
        pairs = pairs(invoice, Map.get(context.links, invoice.id, []), context),
        pairs != [] do
      %__MODULE__{
        organization_id: organization_id,
        invoice_id: invoice.id,
        issued_on: invoice.issue_date,
        kind: kind(invoice),
        pairs: pairs,
        wrong_pairs: other_invoices(pairs, Map.get(context.links, invoice.id, []), context)
      }
    end
  end

  defp pairs(invoice, [], context) do
    for transaction <- Windowing.pre_filter_invoice_transactions(invoice, context.transactions),
        Refusals.refused?(context.refusals, invoice, transaction),
        do: pair(invoice, transaction, false)
  end

  defp pairs(invoice, [%{transaction_id: paid_by, at: at}], context) do
    candidates =
      invoice
      |> Windowing.pre_filter_invoice_transactions(context.transactions)
      |> Enum.filter(fn transaction ->
        transaction.id == paid_by or pending?(transaction, at, context.linked_at) or
          Refusals.refused?(context.refusals, invoice, transaction)
      end)

    # Without the payment among the candidates the model never had this choice.
    if context.invoices_paid[paid_by] == 1 and
         not MapSet.member?(context.guessed, {invoice.id, paid_by}) and
         Enum.any?(candidates, &(&1.id == paid_by)),
       do: Enum.map(candidates, &pair(invoice, &1, &1.id == paid_by)),
       else: []
  end

  defp pairs(_invoice, _paid_in_parts, _context), do: []

  defp other_invoices([_ | _], [%{invoice_id: id, transaction_id: paid_by, at: at}], context) do
    [payment] =
      for transaction <- context.all_transactions, transaction.id == paid_by, do: transaction

    for other <- context.invoices,
        other.id != id,
        pending?(other, at, context.linked_at),
        [_payment] <- [Windowing.pre_filter_invoice_transactions(other, [payment])],
        do: pair(other, payment, false)
  end

  defp other_invoices(_pairs, _links, _context), do: []

  defp linked_at(links, key) do
    links
    |> Enum.group_by(&Map.fetch!(&1, key), & &1.at)
    |> Map.new(fn {id, times} -> {id, Enum.min(times, DateTime)} end)
  end

  defp pair(invoice, transaction, match?) do
    %{
      invoice_id: invoice.id,
      transaction_id: transaction.id,
      kind: kind(invoice),
      features: ParametrizedResult.generate_parametrized_result(invoice, transaction),
      match?: match?,
      contradicted?: Certainty.contradicted?(invoice, transaction)
    }
  end

  # Whether the invoice or the transaction waited for its other side at that moment.
  defp pending?(record, at, linked_at) do
    taken_at = linked_at[record.id]

    not DateTime.after?(record.inserted_at, at) and
      not (taken_at != nil and DateTime.before?(taken_at, at)) and
      not (settled_otherwise?(record) and DateTime.before?(record.updated_at, at))
  end

  # When that happened is not recorded, only that it was no later than the last change. One changed
  # since stays among the wrong pairs, which it is in any case. A salary's transfer always stays: it
  # waited too until somebody assigned it, and linking it to an invoice is the mistake to rule out.
  defp settled_otherwise?(%Transaction{} = transaction),
    do: transaction.skip_invoicing or transaction.delegation_id != nil

  defp settled_otherwise?(invoice), do: invoice.skip_invoicing

  defp kind(%SalesInvoice{}), do: :sales
  defp kind(%CostInvoice{payment_method: method}) when method in [:card, :mobile], do: :card
  defp kind(%CostInvoice{}), do: :cost

  # What automatic matching reads, in whatever state the invoices are by now.
  defp invoices(scope) do
    cost =
      Invoicing.list_cost_invoices!(%{merge_corrections: true},
        load: [:effective_amount],
        scope: scope
      )

    sales =
      Invoicing.list_sales_invoices!(%{submission: :confirmed},
        query: Ash.Query.filter(SalesInvoice, do: SalesInvoice.payable_filter()),
        load: [:effective_buyer_display_name_label, :effective_amount_due],
        scope: scope
      )

    cost ++ sales
  end

  defp transactions(scope) do
    Finances.list_transactions!(%{date_from: ~D[2000-01-01], date_to: ~D[2100-12-30]},
      load: [:amount],
      scope: scope
    )
  end

  defp links(scope) do
    for {resource, key} <- [
          {CostInvoiceTransaction, :cost_invoice_id},
          {SalesInvoiceTransaction, :sales_invoice_id}
        ],
        link <- Ash.read!(resource, scope: scope) do
      %{
        invoice_id: Map.fetch!(link, key),
        transaction_id: link.transaction_id,
        at: link.inserted_at
      }
    end
  end

  # The pairs a language model linked (`HistoryReconciliation`), unless a person linked them again.
  defp guessed(invoices, scope) do
    connections =
      for {resource, invoices} <- Enum.group_by(invoices, & &1.__struct__),
          # Newest first.
          event <-
            Events.list_events!(
              %{
                record_ids: Enum.map(invoices, & &1.id),
                resource: resource,
                actions: [:connect_transactions]
              },
              scope: scope
            ),
          transaction_id <- List.wrap(event.data["transaction_ids"]),
          do: {{event.record_id, transaction_id}, event.metadata["source"]}

    for {pair, "history_reconciliation"} <- Enum.uniq_by(connections, &elem(&1, 0)),
        into: MapSet.new(),
        do: pair
  end
end
