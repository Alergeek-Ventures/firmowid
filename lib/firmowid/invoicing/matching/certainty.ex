defmodule Firmowid.Invoicing.Matching.Certainty do
  @moduledoc """
  Decides whether a pair may be linked without asking anyone.

  The model's score adds up separate signals, so a few strong ones can outweigh what a person would
  not overlook. A pair with such a contradiction is only proposed.

  The score judges a pair alone, so it cannot tell that another payment or invoice fits as well,
  which is how most wrong pairs with a high score come about. `links/1` sees them all.
  """

  alias Firmowid.Invoicing.Matching.InvoiceNumber
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.RegressionPredictor

  # Names of unrelated companies stay below it, a card terminal's name of the seller above.
  @same_name 0.8
  @same_account 0.9

  # Scores of `RegressionPredictor`, so new weights need them checked again.
  @fits 0.95
  @could_fit 0.8

  # A card is often charged a little before the invoice is issued. Earlier than that it is likely
  # the payment of an older invoice for the same amount, such as last month's subscription.
  @days_before_issue 7

  # Invoices are added one after another, so for a while the only fitting one may be the wrong one.
  @hours_to_wait 1

  @type pair :: {invoice :: struct(), transaction :: struct(), score :: float()}

  @doc "Whether the score is high enough for `links/1` to take the pair into account."
  @spec could_fit?(float()) :: boolean()
  def could_fit?(score), do: score >= @could_fit

  @doc """
  Chooses the pairs to link automatically from all the pairs of the invoices and transactions that
  wait and `could_fit?/1`: those `certain?/3` accepts, best first, and then those that are the only
  fitting ones left for both their invoice and their transaction. None of them share an invoice or
  a transaction.
  """
  @spec links([pair()]) :: [pair()]
  def links(pairs) do
    certain =
      pairs
      |> Enum.filter(fn {invoice, transaction, score} ->
        certain?(invoice, transaction, score)
      end)
      |> Enum.sort_by(fn {_invoice, _transaction, score} -> score end, :desc)
      |> Enum.reduce([], fn pair, chosen ->
        if free?(pair, chosen), do: [pair | chosen], else: chosen
      end)
      |> Enum.reverse()

    certain ++ (pairs |> Enum.filter(&free?(&1, certain)) |> only_fitting())
  end

  defp free?({invoice, transaction, _score}, chosen) do
    not Enum.any?(chosen, fn {taken_invoice, taken_transaction, _score} ->
      taken_invoice.id == invoice.id or taken_transaction.id == transaction.id
    end)
  end

  defp only_fitting(pairs) do
    by_invoice =
      Enum.frequencies_by(pairs, fn {invoice, _transaction, _score} -> invoice.id end)

    by_transaction =
      Enum.frequencies_by(pairs, fn {_invoice, transaction, _score} -> transaction.id end)

    Enum.filter(pairs, fn {invoice, transaction, score} ->
      score >= @fits and by_invoice[invoice.id] == 1 and by_transaction[transaction.id] == 1 and
        Date.diff(invoice.issue_date, transaction.booking_date) <= @days_before_issue and
        DateTime.diff(DateTime.utc_now(), invoice.inserted_at, :hour) >= @hours_to_wait and
        same_direction?(invoice, transaction) and not contradicted?(invoice, transaction)
    end)
  end

  # The model compares amounts without their signs, so a refund looks like a cost to it.
  defp same_direction?(invoice, transaction) do
    Money.negative?(ParametrizedResult.invoice_amount(invoice)) ==
      Money.negative?(transaction.amount)
  end

  @doc "Whether the pair with this score is sure enough to be linked, whatever else is there."
  @spec certain?(struct(), struct(), float()) :: boolean()
  def certain?(invoice, transaction, score) do
    RegressionPredictor.confident_match?(score) and not contradicted?(invoice, transaction)
  end

  defp contradicted?(invoice, transaction),
    do: names_another_invoice?(invoice, transaction) or only_number_agrees?(invoice, transaction)

  defp names_another_invoice?(invoice, transaction) do
    InvoiceNumber.another_named?(
      transaction.remittance_information_unstructured,
      ParametrizedResult.invoice_identifier(invoice),
      invoice.ksef_number
    )
  end

  # Two sellers may give their invoices the same number.
  defp only_number_agrees?(invoice, transaction) do
    features = ParametrizedResult.generate_parametrized_result(invoice, transaction)
    amount = ParametrizedResult.invoice_amount(invoice)

    features.transaction_side_similarity < @same_name and
      features.bank_account_similarity < @same_account and
      not Money.equal?(Money.abs(amount), Money.abs(transaction.amount))
  end
end
