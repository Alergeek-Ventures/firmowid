defmodule Firmowid.Taxes.Forecast.IncomeEntriesTest do
  @moduledoc """
  Tests which cost invoices with a refund the income tax forecast counts as a cost.
  """

  use ExUnit.Case, async: true

  alias Firmowid.Taxes.Forecast.IncomeEntries

  # An overpaid VAT invoice states only the refund left, while the advances a settlement invoice
  # deducts are costs of their own, which its refund lowers.
  test "leaves out an overpaid invoice and counts a settlement invoice's refund" do
    refund = fn type ->
      %{
        invoice_type: type,
        amount: Money.new(:PLN, "30.00"),
        vat_amount: nil,
        sale_date: ~D[2026-02-10],
        issue_date: ~D[2026-02-10]
      }
    end

    documents = %{
      sales_invoices: [],
      cost_invoices: [refund.(:vat), refund.(:roz)],
      salaries: [],
      delegations: [],
      skipped_transactions: [],
      categories: %{}
    }

    assert [%{amount: amount}] =
             IncomeEntries.build(documents, %{is_vat_payer: true, legal_form: nil}, nil)

    assert Decimal.equal?(amount, Decimal.new("-30.00"))
  end
end
