defmodule Firmowid.Invoicing.Matching.Certainty do
  @moduledoc """
  Decides whether a pair may be linked without asking anyone.

  The model's score adds up separate signals, so a few strong ones can outweigh what a person would
  not overlook. A pair with such a contradiction is only proposed.
  """

  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.InvoiceNumber
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.RegressionPredictor
  alias Firmowid.Invoicing.Matching.Windowing
  alias Firmowid.Invoicing.SalesInvoice

  # Names of unrelated companies stay below it, a card terminal's name of the seller above.
  @same_name 0.8
  @same_account 0.9

  @typedoc "Whether a pair may be linked automatically and, if not, the first rule against it."
  @type judgement :: :certain | {:uncertain, reason :: atom()}

  @doc "Whether the pair with this score is sure enough to be linked automatically."
  @spec certain?(struct(), struct(), float()) :: boolean()
  def certain?(invoice, transaction, score), do: judge(invoice, transaction, score) == :certain

  @doc "The same as `certain?/3`, with the reason of a refusal."
  @spec judge(struct(), struct(), float()) :: judgement()
  def judge(invoice, transaction, score) do
    cond do
      not RegressionPredictor.confident_match?(score) -> {:uncertain, :score}
      not closes_rest?(invoice, transaction) -> {:uncertain, :not_the_exact_rest}
      # By then a person may have settled the invoice in another way.
      Windowing.booked_late?(invoice, transaction) -> {:uncertain, :booked_late}
      true -> judge_contradictions(invoice, transaction)
    end
  end

  @doc "Whether the title names another invoice, or nothing but the number tells that it is this one."
  @spec contradicted?(struct(), struct()) :: boolean()
  def contradicted?(invoice, transaction), do: judge_contradictions(invoice, transaction) != :certain

  @doc "The same as `contradicted?/2`, with the reason: `:certain` when nothing contradicts the pair."
  @spec judge_contradictions(struct(), struct()) :: judgement()
  def judge_contradictions(invoice, transaction) do
    cond do
      names_another_invoice?(invoice, transaction) -> {:uncertain, :names_another_invoice}
      only_number_agrees?(invoice, transaction) -> {:uncertain, :only_number_agrees}
      true -> :certain
    end
  end

  # The rest of a partly paid invoice is often small, so an unrelated transfer of the same client may
  # look like it. Only one that names the invoice and pays exactly the rest is sure.
  defp closes_rest?(%SalesInvoice{outstanding_amount: left, effective_amount_due: due} = invoice, transaction) do
    Money.zero?(left) or Money.equal?(left, due) or
      names_and_pays?(invoice, left, transaction.amount, transaction)
  end

  defp closes_rest?(%CostInvoice{unpaid_rest: %Money{} = rest} = invoice, transaction),
    do: names_and_pays?(invoice, rest, Money.negate!(transaction.amount), transaction)

  defp closes_rest?(_cost_invoice, _transaction), do: true

  defp names_and_pays?(invoice, rest, paid, transaction) do
    Money.equal?(rest, paid) and
      ParametrizedResult.generate_parametrized_result(invoice, transaction).invoice_identifier_present_in_remittance_information_unstructured ==
        1
  end

  defp names_another_invoice?(invoice, transaction) do
    InvoiceNumber.another_named?(
      transaction.remittance_information_unstructured,
      ParametrizedResult.invoice_identifier(invoice),
      invoice.ksef_number,
      ParametrizedResult.title_amounts(invoice, transaction)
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
