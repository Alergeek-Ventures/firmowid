defmodule Firmowid.Invoicing.Matching.ParametrizedResultRatesTest do
  @moduledoc false
  use Firmowid.DataCase

  alias Firmowid.Currencies.Converter
  alias Firmowid.Currencies.DatabaseCache
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.ParametrizedResult

  # The rates of the other tests are the same on every day. Here they are read as in production, where
  # a day may have none.
  setup_all do
    original_config = Application.get_env(:firmowid, Converter)
    Application.put_env(:firmowid, Converter, rates_provider: :api)

    on_exit(fn -> Application.put_env(:firmowid, Converter, original_config) end)
  end

  setup do
    Cachex.clear!(:currencies)
    :ok
  end

  test "converts a cost with a misread due date at the rate of its issue date" do
    DatabaseCache.store_historic_rates(
      nil,
      %{"PLN" => Decimal.new("1.0"), "EUR" => Decimal.new("0.25")},
      ~D[2025-01-15]
    )

    invoice = %CostInvoice{
      effective_amount: Money.new!("EUR", "-100.00"),
      issue_date: ~D[2025-01-15],
      # No rate exists for such a day.
      due_date: ~D[1970-01-01],
      invoice_identifier: "FV 1/01/2025"
    }

    transfer = %Transaction{amount: Money.new!("PLN", "-400.00"), booking_date: ~D[2025-01-20]}

    result = ParametrizedResult.generate_parametrized_result(invoice, transfer)

    assert result.relative_amount_difference == 0.0
  end
end
