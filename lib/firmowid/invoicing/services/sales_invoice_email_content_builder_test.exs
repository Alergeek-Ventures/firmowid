defmodule Firmowid.Invoicing.Services.SalesInvoiceEmailContentBuilderTest do
  use ExUnit.Case, async: true

  alias Firmowid.Invoicing.Services.SalesInvoiceEmailContentBuilder

  @ksef_number "1234567890-20260801-0123456789AB-CD"

  @invoice %{
    buyer_country: "PL",
    buyer_type: :company,
    buyer_pesel: nil,
    buyer_display_name: "Lumen Studio",
    invoice_number: "FV/1/2026",
    ksef_number: @ksef_number,
    effective_due_date: ~D[2026-09-01],
    seller_display_name: "Acme <sp. z o.o.>",
    effective_amount_due: Money.new(:PLN, "12300.00"),
    outstanding_amount: Money.new(:PLN, "12300.00"),
    ksef_invoice_kind: :vat,
    is_paid_on_issue: false,
    is_correction: false,
    is_corrected: false,
    payment_method: :transfer,
    seller_account_number: "61 1090 1014 0000 0712 1981 2874",
    seller_account_swift: "WBKPPLPP",
    seller_account_bank_name: "Bank Przykładowy",
    seller_account_description: "Rachunek VAT",
    third_parties: []
  }

  test "builds a Polish sales invoice email with the amount and transfer details" do
    share_url = "https://firmowid.example/faktury/FV-1"

    assert {"Faktura FV/1/2026", text, html} =
             SalesInvoiceEmailContentBuilder.build(@invoice, :basic, share_url, true, false, [])

    assert html =~ "<!doctype html>"
    assert html =~ "Faktura od Acme &lt;sp. z o.o.&gt;"
    assert html =~ "1 września 2026"
    assert html =~ "61 1090 1014 0000 0712 1981 2874"
    assert html =~ "SWIFT"
    assert html =~ "WBKPPLPP"
    assert text =~ "SWIFT: WBKPPLPP"
    assert html =~ "Bank Przykładowy"
    assert text =~ "Bank: Bank Przykładowy"
    assert text =~ "Opis rachunku: Rachunek VAT"
    assert text =~ "12\u00A0300,00\u00A0zł"
    assert text =~ share_url
  end

  # From 2027 a transfer between active VAT payers must name the invoice by its KSeF number.
  test "the invoice and the reminder tell a Polish company to pay with the KSeF number" do
    for type <- [:basic, :reminder] do
      {_subject, text, html} =
        SalesInvoiceEmailContentBuilder.build(@invoice, type, nil, true, false, [])

      assert text =~ "Tytuł przelewu: #{@ksef_number}, FV/1/2026\n"
      assert html =~ "#{@ksef_number}, FV/1/2026"
    end
  end

  test "other buyers, corrected invoices and invoices without a KSeF number keep the invoice number alone" do
    for changes <- [
          %{ksef_number: nil},
          %{buyer_type: :individual},
          %{buyer_country: "DE"},
          %{is_corrected: true},
          %{ksef_invoice_kind: :kor, is_correction: true}
        ] do
      {_subject, text, _html} =
        @invoice
        |> Map.merge(changes)
        |> SalesInvoiceEmailContentBuilder.build(:reminder, nil, true, false, [])

      assert {changes, text =~ ~r/title: FV\/1\/2026$|Tytuł przelewu: FV\/1\/2026$/mu} ==
               {changes, true}
    end
  end

  test "a reminder for a partly paid invoice asks for what is left and says what was received" do
    invoice =
      Map.merge(@invoice, %{
        effective_amount_due: Money.new(:PLN, "2460.00"),
        outstanding_amount: Money.new(:PLN, "1070.00"),
        latest_correction: nil
      })

    text =
      SalesInvoiceEmailContentBuilder.reminder_message(
        invoice,
        "https://firmowid.example/faktury/FV-1"
      )

    assert text =~ "Do zapłaty: 1070,00\u00A0zł"

    assert text =~
             "Otrzymaliśmy 1390,00\u00A0zł z 2460,00\u00A0zł. Do zapłaty zostało 1070,00\u00A0zł."

    {_subject, basic_text, _html} =
      SalesInvoiceEmailContentBuilder.build(invoice, :basic, nil, true, false, [])

    assert basic_text =~ "Do zapłaty: 2460,00\u00A0zł"
    refute basic_text =~ "Otrzymaliśmy"
  end
end
