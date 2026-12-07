defmodule Firmowid.Invoicing.Services.SalesInvoiceEmailContentBuilderTest do
  use ExUnit.Case, async: true

  alias Firmowid.Invoicing.Services.SalesInvoiceEmailContentBuilder

  test "builds a Polish sales invoice email with the amount and transfer details" do
    invoice = %{
      buyer_country: "PL",
      buyer_display_name: "Lumen Studio",
      invoice_number: "FV/1/2026",
      due_date: ~D[2026-09-01],
      seller_display_name: "Acme <sp. z o.o.>",
      amount_due: Money.new(:PLN, "12300.00"),
      ksef_invoice_kind: :vat,
      is_paid_on_issue: false,
      is_correction: false,
      payment_method: :transfer,
      seller_account_number: "61 1090 1014 0000 0712 1981 2874",
      seller_account_swift: "WBKPPLPP",
      third_parties: []
    }

    share_url = "https://firmowid.example/faktury/FV-1"

    assert {"Faktura FV/1/2026", text, html} =
             SalesInvoiceEmailContentBuilder.build(invoice, :basic, share_url, true, [])

    assert html =~ "<!doctype html>"
    assert html =~ "Faktura od Acme &lt;sp. z o.o.&gt;"
    assert html =~ "01.09.2026"
    assert html =~ "61 1090 1014 0000 0712 1981 2874"
    assert html =~ "SWIFT"
    assert html =~ "WBKPPLPP"
    assert text =~ "SWIFT: WBKPPLPP"
    assert text =~ "12\u00A0300,00\u00A0zł"
    assert text =~ share_url
  end

  test "asks the buyer of a factored invoice to pay the factor" do
    invoice = %{
      buyer_country: "PL",
      buyer_display_name: "Gmina Przykładowo",
      invoice_number: "FV/2/2026",
      due_date: ~D[2026-09-01],
      seller_display_name: "Acme Sp. z o.o.",
      amount_due: Money.new(:PLN, "100.00"),
      ksef_invoice_kind: :vat,
      is_paid_on_issue: false,
      is_correction: false,
      payment_method: :transfer,
      seller_account_number: "11 1111 1111 1111 1111 1111 1111",
      seller_account_swift: nil,
      third_parties: [
        %{
          role: :factor,
          full_name: "Faktor Przykładowy Sp. z o.o.",
          account_number: "61 1090 1014 0000 0712 1981 2874",
          account_swift: nil
        }
      ]
    }

    {_subject, text, _html} =
      SalesInvoiceEmailContentBuilder.build(invoice, :basic, nil, true, [])

    assert text =~ "61 1090 1014 0000 0712 1981 2874"
    refute text =~ "11 1111 1111"
  end
end
