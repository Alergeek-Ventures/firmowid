defmodule Firmowid.Invoicing.Matching.RegressionPredictorTest do
  use ExUnit.Case, async: true

  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.RegressionPredictor

  # A payment within three days of the invoice, for its exact amount and in its
  # currency, from its counterparty and bank account, quoting its amount and number.
  @good_match %ParametrizedResult{
    days_lag_le_3: 1.0,
    days_lag_le_7: 0.0,
    days_lag_le_30: 0.0,
    days_lag_gt_30: 0.0,
    signed_amount_match: 1.0,
    relative_amount_difference: 0.0,
    transaction_side_similarity: 1.0,
    bank_account_similarity: 1.0,
    is_same_currency: 1.0,
    amount_present_in_remittance_information_unstructured: 1.0,
    invoice_identifier_present_in_remittance_information_unstructured: 1.0
  }

  test "a payment that agrees in everything is confident" do
    assert @good_match |> RegressionPredictor.score() |> RegressionPredictor.confident_match?()
  end

  test "the model weighs exactly the features a pair has" do
    features = @good_match |> Map.from_struct() |> Map.keys()

    assert Enum.sort(RegressionPredictor.features()) == Enum.sort(features)
  end
end
