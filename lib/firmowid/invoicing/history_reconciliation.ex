defmodule Firmowid.Invoicing.HistoryReconciliation do
  @moduledoc """
  Settles the invoices a KSeF history import brings in, which `Changes.ReconcileHistory` marks as
  awaiting it. They were paid or settled before Firmowid saw them, so each one is either linked to
  the bank transaction that paid it or skipped, never left among the unpaid invoices. An invoice the
  company linked or skipped meanwhile keeps that.

  The transactions the matching model scores for an invoice (`InvoiceMatching`) are its candidates,
  except those a person refused and those that paid another seller (`Matching.OtherSellers`).
  A candidate the model is sure of is linked as automatic matching would link it. Otherwise a small
  language model reads the invoice and its candidates and links the one that pays it, or skips the
  invoice when none clearly does. An invoice without candidates, such as one from before the bank
  history, is skipped without asking.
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
  alias Firmowid.Invoicing.Services.OpenAIStructuredResponse

  require Ash.Query

  @candidates 5

  @instructions """
  You reconcile a company's past invoice with its bank account. The invoice was issued months ago,
  so it was most likely paid or settled long ago. You get the invoice and up to five numbered bank
  transactions with an amount close to it, each with the score from 0 to 1 of a statistical
  matching model.

  Choose the transaction that pays this invoice only when it clearly refers to it: the invoice
  number in its title, the counterparty's name or bank account, and a date that fits the invoice.
  Invoices of one counterparty with equal amounts are told apart by the number in the title and
  by the dates. When no transaction clearly pays the invoice, answer 0: the invoice is then set
  aside as settled outside this account. When in doubt, answer 0, since a wrong link takes the
  transaction away from the invoice it really pays.

  Give the reason in one short sentence in Polish.
  """

  @response_format %{
    type: "json_schema",
    name: "history_reconciliation",
    strict: true,
    schema: %{
      type: "object",
      properties: %{
        candidate: %{type: "integer", description: "The number of the paying transaction, or 0."},
        reason: %{type: "string"}
      },
      required: ["candidate", "reason"],
      additionalProperties: false
    }
  }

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
        load: [
          :original_invoice,
          :reconciliation_status,
          :effective_amount,
          :effective_seller_display_name,
          :effective_seller
        ],
        scope: scope
      )

    sales =
      Invoicing.list_sales_invoices!(%{},
        query:
          SalesInvoice
          |> awaiting(limit)
          |> Ash.Query.filter(do: SalesInvoice.revenue_filter()),
        load: [:reconciliation_status, :effective_buyer_display_name_label, :effective_amount_due],
        scope: scope
      )

    Enum.sort_by(cost ++ sales, & &1.issue_date, Date)
  end

  defp awaiting(resource, limit) do
    resource
    |> Ash.Query.filter(awaiting_history_reconciliation)
    |> Ash.Query.sort(issue_date: :asc)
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
         [{transaction, score} | _] = candidates <- candidates(invoice, transactions, scope) do
      if Certainty.certain?(invoice, transaction, score) do
        link(
          invoice,
          transaction,
          %{source: :auto_match, confidence_score: score},
          transactions,
          scope
        )
      else
        case choose(invoice, candidates) do
          {transaction, reason} ->
            link(
              invoice,
              transaction,
              %{source: :history_reconciliation, reason: reason},
              transactions,
              scope
            )

          nil ->
            mark(invoice, :skip, scope)
            transactions
        end
      end
    else
      true ->
        mark(invoice, :keep, scope)
        transactions

      [] ->
        mark(invoice, :skip, scope)
        transactions
    end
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
    |> Enum.take(@candidates)
  end

  defp choose(invoice, candidates) do
    format =
      put_in(
        @response_format.schema.properties.candidate[:enum],
        Enum.to_list(0..length(candidates))
      )

    case OpenAIStructuredResponse.request!(@instructions, prompt(invoice, candidates), format, []) do
      %{"candidate" => 0} ->
        nil

      %{"candidate" => number, "reason" => reason} ->
        {candidates |> Enum.at(number - 1) |> elem(0), reason}
    end
  end

  # The company may have linked the invoice or the transaction while the model answered.
  defp link(invoice, transaction, metadata, transactions, scope) do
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
        connect(invoice, transaction, metadata, scope)
        mark(invoice, :keep, scope)
        others
    end
  end

  defp mark(invoice, :keep, scope), do: settle_history(invoice, false, scope)

  defp mark(invoice, :skip, scope), do: settle_history(invoice, not settled?(reload(invoice, scope)), scope)

  defp prompt(invoice, candidates) do
    transactions =
      candidates
      |> Enum.with_index(1)
      |> Enum.map_join("\n", fn {{transaction, score}, number} ->
        "#{number}. #{transaction.booking_date}, #{Money.to_string!(transaction.amount)}, " <>
          "nadawca: #{transaction.debtor_name} (#{transaction.debtor_account}), " <>
          "odbiorca: #{transaction.creditor_name} (#{transaction.creditor_account}), " <>
          "tytuł: #{transaction.remittance_information_unstructured}, " <>
          "wynik modelu: #{Float.round(score, 3)}"
      end)

    invoice_lines(invoice) <> "\n\nPrzelewy:\n" <> transactions
  end

  defp invoice_lines(%CostInvoice{} = invoice) do
    """
    Faktura kosztowa (firma płaci sprzedawcy)
    numer: #{invoice.invoice_identifier}
    sprzedawca: #{invoice.effective_seller_display_name || invoice.effective_seller}
    NIP sprzedawcy: #{invoice.seller_nip}
    konto sprzedawcy: #{invoice.account_number}
    kwota: #{Money.to_string!(Money.abs(invoice.effective_amount))}
    wystawiona: #{invoice.issue_date}, termin płatności: #{invoice.due_date}\
    """
  end

  defp invoice_lines(%SalesInvoice{} = invoice) do
    """
    Faktura sprzedaży (nabywca płaci firmie)
    numer: #{invoice.invoice_number}
    nabywca: #{invoice.effective_buyer_display_name_label}
    NIP nabywcy: #{invoice.buyer_id}
    konto firmy na fakturze: #{invoice.seller_account_number}
    kwota do zapłaty: #{Money.to_string!(invoice.effective_amount_due)}
    wystawiona: #{invoice.issue_date}, termin płatności: #{invoice.due_date}\
    """
  end

  defp reload(%CostInvoice{id: id}, scope),
    do: Invoicing.get_cost_invoice!(id, load: [:reconciliation_status], scope: scope)

  defp reload(%SalesInvoice{id: id}, scope),
    do: Invoicing.get_sales_invoice!(id, load: [:reconciliation_status], scope: scope)

  defp connect(%CostInvoice{} = invoice, transaction, metadata, scope) do
    Invoicing.connect_cost_invoice_transactions!(invoice, [transaction.id],
      scope: scope,
      context: %{ash_events_metadata: metadata}
    )
  end

  defp connect(%SalesInvoice{} = invoice, transaction, metadata, scope) do
    Invoicing.connect_sales_invoice_transactions!(invoice, [transaction.id],
      scope: scope,
      context: %{ash_events_metadata: metadata}
    )
  end

  defp settle_history(%CostInvoice{} = invoice, skip, scope),
    do: Invoicing.settle_cost_invoice_history!(invoice, skip, scope: scope)

  defp settle_history(%SalesInvoice{} = invoice, skip, scope),
    do: Invoicing.settle_sales_invoice_history!(invoice, skip, scope: scope)
end
