defmodule Firmowid.Invoicing.Matching.OnlyFitting do
  @moduledoc """
  Finds the likely pairs that may be linked without asking anyone, because nothing else fits.

  The score judges a pair alone, so it cannot tell that another payment or invoice fits as well,
  which is how most wrong pairs with a high score come about. This module sees them all, and links
  only a payment of exactly the invoice's amount.
  """

  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.Certainty
  alias Firmowid.Invoicing.Matching.CounterpartyIdentity
  alias Firmowid.Invoicing.Matching.InvoiceNumber
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CounterpartyDetection
  alias Firmowid.LocalDate

  # Scores of `RegressionPredictor`, so new weights need them checked again.
  @fits 0.95
  @could_fit 0.8

  # A card is often charged a little before the invoice is issued. Earlier than that it is likely
  # the payment of an older invoice for the same amount, such as last month's subscription.
  @days_before_issue 7

  # Invoices are added one after another, so for a while the only fitting one may be the wrong one.
  @hours_to_wait 1

  # Another invoice for the same amount this close may be the one paid: a charge that recurs monthly
  # or quarterly, a second order, an invoice issued anew.
  @days_between_equal 95

  # Shorter than a month, or every payment of a subscription would be a twin of the last one.
  @days_between_twins 21

  @type pair :: {invoice :: struct(), transaction :: struct(), score :: float()}

  @doc """
  Whether the pair competes with the others for its invoice and its transaction: it is likely, or the
  amounts are equal, as a payment gateway or a long delay leaves a right pair with a low score.
  """
  @spec could_fit?(struct(), struct(), float()) :: boolean()
  def could_fit?(invoice, transaction, score), do: score >= @could_fit or equal_amounts?(invoice, transaction)

  defp equal_amounts?(invoice, transaction),
    do: Money.equal?(ParametrizedResult.invoice_amount(invoice), transaction.amount)

  @doc """
  Chooses the likely pairs from all those of the waiting invoices and transactions that
  `could_fit?/3`: each is the only one of its invoice and of its transaction, and was booked and
  added to Firmowid on `since` or later. Only those that `without_other_documents/2` and
  `without_twin_payments/2` leave may be linked.
  """
  @spec choose([pair()], Date.t()) :: [pair()]
  def choose(pairs, since) do
    by_invoice =
      Enum.frequencies_by(pairs, fn {invoice, _transaction, _score} -> invoice.id end)

    by_transaction =
      Enum.frequencies_by(pairs, fn {_invoice, transaction, _score} -> transaction.id end)

    Enum.filter(pairs, fn {invoice, transaction, score} ->
      score >= @fits and by_invoice[invoice.id] == 1 and by_transaction[transaction.id] == 1 and
        not Date.before?(transaction.booking_date, since) and added?(invoice, since) and
        Date.diff(invoice.issue_date, transaction.booking_date) <= @days_before_issue and
        equal_amounts?(invoice, transaction) and
        not Certainty.contradicted?(invoice, transaction) and
        not InvoiceNumber.other_document_named?(transaction.remittance_information_unstructured)
    end)
  end

  defp added?(invoice, since) do
    added_at = added_at(invoice)

    added_at != nil and not Date.before?(LocalDate.of(added_at), since) and
      DateTime.diff(DateTime.utc_now(), added_at, :hour) >= @hours_to_wait
  end

  # A sales invoice may have been a draft for long: it is locked once it is issued, and unlocked
  # when KSeF did not accept it. A pro forma never is, so it only competes.
  defp added_at(%SalesInvoice{locked_at: nil}), do: nil

  defp added_at(%SalesInvoice{locked_at: locked_at, inserted_at: inserted_at}),
    do: Enum.max([locked_at, inserted_at], DateTime)

  defp added_at(%CostInvoice{inserted_at: inserted_at}), do: inserted_at

  @doc "The booking dates of the transactions `without_twin_payments/2` has to know."
  @spec booking_dates([pair(), ...]) :: Date.Range.t()
  def booking_dates(pairs) do
    {first, last} =
      pairs
      |> Enum.map(fn {_, transaction, _} -> transaction.booking_date end)
      |> Enum.min_max(Date)

    Date.range(Date.add(first, -@days_between_twins), Date.add(last, @days_between_twins))
  end

  @doc """
  Leaves out the pairs whose counterparty has another document that may be the one paid.

  That is any that waits for a payment or for the rest of one, whatever its amount and date: the
  payment may be an instalment, a prepaid invoice's remainder, a sum of two or a very late one. One
  settled already counts when it is for the same amount and issued in the #{@days_between_equal}
  days around, since the payment may have been meant for it.

  `documents` are all of that side, whatever became of them, with drafts and pro formas
  (`ProFormaInvoice.Document.for_matching/1`).
  """
  @spec without_other_documents([pair()], [struct()]) :: [pair()]
  def without_other_documents(pairs, documents) do
    identities = Map.new(documents, &{&1.id, CounterpartyIdentity.of(&1)})
    due = due_by_transaction(documents)

    Enum.reject(pairs, fn {invoice, _transaction, _score} ->
      # Deleted meanwhile when it is not among them.
      identities[invoice.id] == nil or
        Enum.any?(documents, fn document ->
          document.id != invoice.id and (waits?(document, due) or equal?(invoice, document)) and
            CounterpartyIdentity.same?(identities[invoice.id], identities[document.id])
        end)
    end)
  end

  defp waits?(document, due), do: document.reconciliation_status == :pending or paid_in_part?(document, due)

  # What every linked transaction was to cover, as one may pay several documents.
  defp due_by_transaction(documents) do
    for %{transactions: [_ | _] = transactions} = document <- documents,
        transaction <- transactions,
        reduce: %{} do
      due ->
        Map.update(due, transaction.id, [left_to_pay(document)], &[left_to_pay(document) | &1])
    end
  end

  # The linked payments of another currency do not tell what is left.
  defp paid_in_part?(%{transactions: [_ | _] = transactions} = document, due) do
    currency = left_to_pay(document).currency
    paid = Enum.map(transactions, & &1.amount)
    shared = Enum.flat_map(transactions, &List.delete(due[&1.id], left_to_pay(document)))

    Enum.all?(paid ++ shared, &(&1.currency == currency)) and
      Money.compare!(sum(paid, currency), sum([left_to_pay(document) | shared], currency)) == :lt
  end

  defp paid_in_part?(_document, _due), do: false

  defp sum(amounts, currency), do: amounts |> Enum.reduce(Money.zero(currency), &Money.add!/2) |> Money.abs()

  defp equal?(invoice, document) do
    amount = ParametrizedResult.invoice_amount(invoice)

    near?(invoice.issue_date, document.issue_date, @days_between_equal) and
      Enum.any?(amounts(document), &(&1 != nil and Money.equal?(&1, amount)))
  end

  # A draft may have no date yet, nor a currency and so no amount.
  defp near?(_date, nil, _days), do: true
  defp near?(date, other_date, days), do: abs(Date.diff(date, other_date)) <= days

  defp amounts(%CostInvoice{} = invoice), do: [invoice.effective_amount, invoice.amount, left_to_pay(invoice)]

  defp amounts(%SalesInvoice{} = invoice), do: [invoice.effective_amount_due, invoice.amount_due]

  # A cost is negative, and what was paid before the issue is not.
  defp left_to_pay(%CostInvoice{effective_amount: amount, paid_before_issue: paid}) when paid != nil,
    do: Money.add!(amount, Money.new!(amount.currency, paid))

  defp left_to_pay(document), do: ParametrizedResult.invoice_amount(document)

  @doc """
  Leaves out the pairs whose payment has a twin: another one for the same amount to or from the same
  party in the #{@days_between_twins} days around, whatever became of it. One of the two may be
  a double payment, which belongs to no invoice. `transactions` are all booked on the
  `booking_dates/1`.
  """
  @spec without_twin_payments([pair()], [Transaction.t()]) :: [pair()]
  def without_twin_payments(pairs, transactions) do
    Enum.reject(pairs, fn {invoice, transaction, _score} ->
      party = party(invoice, transaction)

      Enum.any?(transactions, fn other ->
        other.id != transaction.id and Money.equal?(other.amount, transaction.amount) and
          near?(transaction.booking_date, other.booking_date, @days_between_twins) and
          Enum.any?(party(invoice, other), &(&1 in party))
      end)
    end)
  end

  defp party(%CostInvoice{}, transaction), do: named(transaction.creditor_name, transaction.creditor_account)

  defp party(%SalesInvoice{}, transaction), do: named(transaction.debtor_name, transaction.debtor_account)

  defp named(name, account) do
    for {kind, value} <- [
          name: CounterpartyDetection.normalize_name(name),
          account: AccountNumber.key(account)
        ],
        value != nil,
        do: {kind, value}
  end
end
