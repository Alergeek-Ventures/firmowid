defmodule Firmowid.Invoicing.Matching.CertaintyTest do
  use ExUnit.Case, async: true

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.Certainty

  test "the same number alone does not make a payment to another seller certain" do
    invoice = %CostInvoice{
      seller: "Acme Sp. z o.o.",
      seller_display_name: "Acme",
      account_number: "PL61109010140000071219812874",
      due_date: ~D[2026-12-15],
      effective_amount: Money.new!("PLN", "-1230.00"),
      invoice_identifier: "FV 12/12/2026"
    }

    payment = %Transaction{
      creditor_name: "Budmax Hurt S.A.",
      creditor_account: "PL27114020040000300201355387",
      booking_date: ~D[2026-12-15],
      amount: Money.new!("PLN", "-1131.60"),
      remittance_information_unstructured: "FV 12/12/2026"
    }

    refute Certainty.certain?(invoice, payment, 1.0)
    # Any other thing that agrees tells the seller or the invoice apart.
    assert Certainty.certain?(invoice, %{payment | amount: invoice.effective_amount}, 1.0)
    assert Certainty.certain?(invoice, %{payment | creditor_name: "ACME SP. Z O.O."}, 1.0)

    assert Certainty.certain?(
             invoice,
             %{payment | creditor_account: "61109010140000071219812874"},
             1.0
           )
  end
end
