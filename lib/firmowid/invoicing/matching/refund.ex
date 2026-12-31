defmodule Firmowid.Invoicing.Matching.Refund do
  @moduledoc """
  What a seller owes back on a cost invoice, in a shape matching can score.

  A refund is a cost payment seen in a mirror: the money comes in and the seller is the payer.
  `documents/1` and `mirror/1` turn the signs and the sides of both records, so the window and the
  score of cost payments hold for refunds as they are. An outgoing transfer is above zero in the
  mirror, where `Matching.Windowing` takes none for a cost invoice.

  What they return is only compared and shown. It has the invoice's id but the values of another
  document, so whoever links reads the invoice again by its id.
  """

  import Ash.Expr

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.RegressionPredictor
  alias Firmowid.Invoicing.Matching.Windowing

  require Ash.Query

  # Names of unrelated companies stay below it, as in `Matching.Certainty`.
  @same_name 0.8
  @same_account 0.9

  # The seller's names are for the screens, which show what `documents/1` returns.
  @loads [
    :effective_amount,
    :effective_due_date,
    :effective_seller,
    :effective_seller_display_name,
    :has_original_invoice,
    correction_invoices: [:reconciliation_status],
    transactions: [:cost_invoices_join_assoc, :sales_invoices_join_assoc]
  ]

  @doc "What a cost invoice needs loaded for the functions of this module."
  @spec loads() :: keyword()
  def loads, do: @loads

  @doc """
  Loads what the functions of this module read, only when the invoice may be owed a refund. That is
  told without a query when the invoice comes with its transactions, and with its corrections if it was
  paid in another currency; it has to have its effective amount.
  """
  @spec load(CostInvoice.t(), Ash.Scope.t()) :: CostInvoice.t()
  def load(invoice, scope) do
    if invoice.skip_invoicing or (told?(invoice) and not possible?(invoice)),
      do: invoice,
      else: Ash.load!(invoice, @loads, scope: scope, lazy?: true)
  end

  defp told?(%{transactions: transactions, correction_invoices: corrections} = invoice),
    do: is_list(transactions) and (is_list(corrections) or paid_in_own_currency?(invoice))

  # An invoice paid with what it costs, or not at all, is ruled out before anything is loaded. A person
  # skipped one so that nothing is looked for.
  defp possible?(invoice), do: not invoice.skip_invoicing and Money.positive?(balance(invoice))

  @doc """
  What the seller still owes back on the invoice after its corrections and linked transfers, or nil.
  """
  @spec owed(CostInvoice.t()) :: Money.t() | nil
  def owed(%CostInvoice{} = invoice) do
    cond do
      not possible?(invoice) -> nil
      # No transfer may be linked to either (`Changes.ValidateTransactionAvailability`): the refund of
      # a correction belongs to its original.
      invoice.has_original_invoice -> nil
      CostInvoice.awaits_overpayment_refund?(invoice) -> nil
      # Without a document that gives money back, a difference is a mistake or a bank's fee.
      refunding(invoice) == [] -> nil
      # A correction linked before its original reached Firmowid may hold the refund already.
      Enum.any?(invoice.correction_invoices, &(&1.reconciliation_status == :matched)) -> nil
      # What a transfer for several invoices paid for this one is not known.
      Enum.any?(invoice.transactions, &shared?/1) -> nil
      true -> balance(invoice)
    end
  end

  @doc """
  What is still to pay on an invoice lowered by a correction that has only the seller's refunds linked, or
  nil. Its payment was unlinked, or never matched.
  """
  @spec missing_payment(CostInvoice.t()) :: Money.t() | nil
  def missing_payment(%CostInvoice{transactions: [_ | _] = transactions, effective_amount: effective} = invoice) do
    # Without a correction it may be a credit note read from a file, which no payment belongs to.
    lowered? = Money.compare!(effective, invoice.amount) == :gt

    if lowered? and not Money.positive?(effective) and
         Enum.all?(transactions, &Money.positive?(&1.amount)) do
      balance = balance(invoice)

      # Zero when the refund came in another currency, so what it takes from the payment is not known.
      if Money.zero?(balance), do: effective, else: balance
    end
  end

  def missing_payment(%CostInvoice{}), do: nil

  # What was paid above the effective amount.
  defp balance(%{transactions: transactions, effective_amount: effective} = invoice) do
    cond do
      paid_in_own_currency?(invoice) ->
        Enum.reduce(transactions, effective, &Money.sub!(&2, &1.amount))

      # Paid in another currency, so nothing can be subtracted: the sum of the open corrections is owed
      # until any transfer comes in. A part paid back then counts as all of it, as the rest is not known.
      Enum.any?(transactions, &Money.positive?(&1.amount)) ->
        Money.zero(effective)

      true ->
        invoice
        |> open_corrections()
        |> Enum.reduce(Money.zero(effective), &Money.add!(&2, &1.amount))
    end
  end

  defp paid_in_own_currency?(%{transactions: transactions, effective_amount: effective}),
    do: Enum.all?(transactions, &same_currency?(&1.amount, effective))

  # The corrections that may have left something to give back. In one currency the amounts tell what was
  # paid above the invoice. In two only the dates do: a payment after a correction already counted it.
  defp open_corrections(%{correction_invoices: corrections, effective_amount: effective} = invoice) do
    dated =
      Enum.filter(corrections, &(&1.issue_date != nil and same_currency?(&1.amount, effective)))

    if paid_in_own_currency?(invoice) do
      dated
    else
      last_paid = invoice.transactions |> Enum.map(& &1.booking_date) |> Enum.max(Date)
      Enum.filter(dated, &Date.after?(&1.issue_date, last_paid))
    end
  end

  defp shared?(%{cost_invoices_join_assoc: cost_invoices, sales_invoices_join_assoc: sales_invoices}),
    do: length(cost_invoices) + length(sales_invoices) > 1

  # The documents that give money back, the oldest first. One without a date has no window to look in.
  defp refunding(invoice) do
    [invoice | open_corrections(invoice)]
    |> Enum.filter(&(&1.issue_date != nil and Money.positive?(&1.amount)))
    |> Enum.sort_by(& &1.issue_date, Date)
  end

  defp same_currency?(one, other), do: Money.to_currency_code(one) == Money.to_currency_code(other)

  @doc """
  The refund as costs to score against transfers from `mirror/1`, none when nothing is owed.

  The seller may pay back all that is owed or a single correction of several, and name the correction
  or the original, so there is one copy of the invoice for each such amount and number.
  """
  @spec documents(CostInvoice.t()) :: [CostInvoice.t()]
  def documents(invoice) do
    case owed(invoice) do
      nil ->
        []

      owed ->
        documents = refunding(invoice)

        single =
          for %{amount: amount} = it <- documents,
              Money.compare!(amount, owed) == :lt,
              do: {amount, it}

        for {amount, document} <- [{owed, List.last(documents)} | single],
            {number, ksef_number} <- numbers(document, invoice) do
          due_date =
            Enum.max([document.due_date || document.issue_date, document.issue_date], Date)

          %{
            invoice
            | effective_amount: Money.negate!(amount),
              unpaid_rest: nil,
              issue_date: document.issue_date,
              due_date: due_date,
              effective_due_date: due_date,
              # A correction may state another account or name of the seller, the one the refund comes from.
              account_number: document.account_number || invoice.account_number,
              seller: document.seller || invoice.seller,
              seller_display_name: document.seller_display_name || invoice.seller_display_name,
              items_list: document.items_list,
              invoice_identifier: number,
              ksef_number: ksef_number
          }
        end
    end
  end

  # The last is the original of a correction Firmowid has without it.
  defp numbers(document, invoice) do
    Enum.uniq(
      [
        {document.invoice_identifier, document.ksef_number},
        {invoice.invoice_identifier, invoice.ksef_number}
      ] ++
        if(invoice.original_invoice_ksef_number,
          do: [{invoice.invoice_identifier, invoice.original_invoice_ksef_number}],
          else: []
        )
    )
  end

  @doc "The transfer as if the company had paid the seller."
  @spec mirror(Transaction.t()) :: Transaction.t()
  def mirror(%Transaction{} = transaction) do
    %{
      transaction
      | amount: Money.negate!(transaction.amount),
        creditor_name: transaction.debtor_name,
        creditor_account: transaction.debtor_account,
        debtor_name: transaction.creditor_name,
        debtor_account: transaction.creditor_account
    }
  end

  @doc """
  Whether the name, the account or the number in the title of the mirrored transfer tells that the
  seller sent it, by the features of the pair. The model never saw refunds and would take the amount
  and the day alone.
  """
  @spec from_seller?(%ParametrizedResult{}) :: boolean()
  def from_seller?(features) do
    features.transaction_side_similarity >= @same_name or
      features.bank_account_similarity >= @same_account or
      features.invoice_identifier_present_in_remittance_information_unstructured == 1.0
  end

  @doc """
  The cost invoices out of `query` the seller still owes money on that one of the transfers may give
  back: corrections and settlement invoices nothing was linked to, and invoices paid before a
  correction lowered them. Without an incoming transfer nothing is read. `pairs/2` tells which fit.
  """
  @spec awaiting(Ash.Query.t() | module(), [Transaction.t()], Ash.Scope.t()) :: [CostInvoice.t()]
  def awaiting(query, transactions, scope) do
    case for(
           %{booking_date: day, amount: amount} <- transactions,
           Money.positive?(amount),
           do: day
         ) do
      [] ->
        []

      days ->
        Invoicing.list_cost_invoices!(%{merge_corrections: true},
          query: refundable(query, Enum.min(days, Date), Enum.max(days, Date)),
          load: @loads,
          scope: scope
        )
    end
  end

  # `refunding` is the other way round of `Matching.Windowing.date_window/1`, for a document that gives
  # money back.
  defp refundable(query, first_day, last_day) do
    due_from = Date.shift(first_day, day: -60)
    issued_to = Date.shift(last_day, day: 30)

    refunding =
      expr(
        amount[:amount] > 0 and issue_date <= ^issued_to and
          (issue_date >= ^due_from or due_date >= ^due_from)
      )

    query
    |> Ash.Query.filter(skip_invoicing == false)
    |> Ash.Query.filter(^refunding or exists(correction_invoices, ^refunding))
    |> Ash.Query.filter(effective_amount[:amount] > 0 or exists(transactions, true))
  end

  @doc """
  The pairs of an invoice and an incoming transfer its seller may have refunded it with, best first,
  each with the document it fits best. The lists, the inbox and its confirmation all ask here.
  So does automatic matching before it links a sale: a transfer that pays back exactly what is owed waits
  for a person.
  """
  @spec pairs([CostInvoice.t()], [Transaction.t()]) :: [
          {CostInvoice.t(), Transaction.t(), float()}
        ]
  def pairs(invoices, transactions) do
    originals = for it <- transactions, Money.positive?(it.amount), into: %{}, do: {it.id, it}
    index = originals |> Map.values() |> Enum.map(&mirror/1) |> Windowing.index()

    pairs =
      for invoice <- invoices,
          document <- documents(invoice),
          mirrored <- Windowing.pre_filter_invoice_transactions(document, index),
          not Windowing.booked_late?(document, mirrored),
          features = ParametrizedResult.generate_parametrized_result(document, mirrored),
          from_seller?(features),
          do: {shown(document), originals[mirrored.id], RegressionPredictor.score(features)}

    pairs
    |> Enum.sort_by(fn {invoice, transaction, score} -> {-score, invoice.id, transaction.id} end)
    |> Enum.uniq_by(fn {document, transaction, _score} -> {document.id, transaction.id} end)
  end

  @doc "One of `documents/1` as the screens show it, with the refund above zero."
  @spec shown(CostInvoice.t()) :: CostInvoice.t()
  def shown(document), do: %{document | effective_amount: Money.negate!(document.effective_amount)}

  @doc "Whether something is owed and a transfer booked today could still be proposed for it."
  @spec expected?(CostInvoice.t(), Date.t()) :: boolean()
  def expected?(invoice, today) do
    Enum.any?(documents(invoice), fn document ->
      {_from, to} = Windowing.date_window(document)
      not Date.after?(today, to)
    end)
  end
end
