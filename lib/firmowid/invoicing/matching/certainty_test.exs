defmodule Firmowid.Invoicing.Matching.CertaintyTest do
  use ExUnit.Case, async: true

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.Certainty
  alias Firmowid.Invoicing.SalesInvoice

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

  test "a title naming another invoice makes a payment that agrees in everything else uncertain" do
    invoice = %CostInvoice{
      seller: "Acme Sp. z o.o.",
      seller_display_name: "Acme",
      due_date: ~D[2026-12-15],
      effective_amount: Money.new!("PLN", "-1230.00"),
      invoice_identifier: "FV 12/12/2026"
    }

    payment = %Transaction{
      creditor_name: "Acme Sp. z o.o.",
      booking_date: ~D[2026-12-15],
      amount: Money.new!("PLN", "-1230.00"),
      remittance_information_unstructured: "FV 13/12/2026"
    }

    refute Certainty.certain?(invoice, payment, 1.0)

    # An amount, of the transfer or of the invoice, is not a number of one.
    refute Certainty.certain?(
             invoice,
             %{payment | remittance_information_unstructured: "Faktura 990 PLN"},
             1.0
           )

    assert Certainty.certain?(
             invoice,
             %{payment | remittance_information_unstructured: "Faktura 1230 PLN"},
             1.0
           )

    assert Certainty.certain?(
             %{invoice | effective_amount: Money.new!("EUR", "-300.00")},
             %{payment | remittance_information_unstructured: "Faktura 300 EUR"},
             1.0
           )
  end

  test "an amount that equals the invoice's number does not make the payment of the rest certain" do
    invoice = %SalesInvoice{
      invoice_number: "FV 100",
      issue_date: ~D[2026-12-01],
      effective_buyer_display_name_label: "Acme Sp. z o.o.",
      effective_amount_due: Money.new!("PLN", "1230.00"),
      outstanding_amount: Money.new!("PLN", "100.00")
    }

    payment = %Transaction{
      debtor_name: "Acme Sp. z o.o.",
      booking_date: ~D[2026-12-15],
      amount: Money.new!("PLN", "100.00"),
      remittance_information_unstructured: "Payment for invoice, 100 PLN"
    }

    assert Certainty.judge(invoice, payment, 1.0) == {:uncertain, :not_the_exact_rest}

    assert Certainty.certain?(
             invoice,
             %{payment | remittance_information_unstructured: "FV 100, 100 PLN"},
             1.0
           )
  end

  test "the whole amount of a partly paid invoice is not its number either" do
    invoice = %SalesInvoice{
      invoice_number: "FV 1230",
      issue_date: ~D[2026-12-01],
      effective_buyer_display_name_label: "Acme Sp. z o.o.",
      effective_amount_due: Money.new!("PLN", "1230.00"),
      outstanding_amount: Money.new!("PLN", "100.00")
    }

    payment = %Transaction{
      debtor_name: "Acme Sp. z o.o.",
      booking_date: ~D[2026-12-15],
      amount: Money.new!("PLN", "100.00")
    }

    for title <- ["Rest of the invoice, 1230 PLN", "Rest of the invoice, 1230,00"] do
      payment = %{payment | remittance_information_unstructured: title}

      assert {title, Certainty.judge(invoice, payment, 1.0)} ==
               {title, {:uncertain, :not_the_exact_rest}}
    end
  end
end
