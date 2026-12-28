defmodule Firmowid.Invoicing.Matching.Certainty do
  @moduledoc """
  Decides whether a pair may be linked without asking anyone.

  The model's score adds up separate signals, so a few strong ones can outweigh what a person would
  not overlook. A pair with such a contradiction is only proposed.
  """

  alias Firmowid.Invoicing.Matching.InvoiceNumber
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.RegressionPredictor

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
    if RegressionPredictor.confident_match?(score),
      do: judge_contradictions(invoice, transaction),
      else: {:uncertain, :score}
  end

  @doc "Whether the title names another invoice, or nothing but the number tells that it is this one."
  @spec contradicted?(struct(), struct()) :: boolean()
  def contradicted?(invoice, transaction), do: judge_contradictions(invoice, transaction) != :certain

  defp judge_contradictions(invoice, transaction) do
    cond do
      names_another_invoice?(invoice, transaction) -> {:uncertain, :names_another_invoice}
      only_number_agrees?(invoice, transaction) -> {:uncertain, :only_number_agrees}
      true -> :certain
    end
  end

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
