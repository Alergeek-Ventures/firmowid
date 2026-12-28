defmodule Firmowid.Invoicing.Matching.InvoiceNumberTest do
  use ExUnit.Case, async: true

  alias Firmowid.Invoicing.Matching.InvoiceNumber
  alias Firmowid.Invoicing.TransferTitle

  @ksef_number "1234567890-20260101-0A7B3C9D1E2F-4A"

  test "names the invoice however people and banks write its number" do
    for {title, number} <- [
          {"FV 12/12/2026", "FV 12/12/2026"},
          {"fv-12-12-2026", "FV 12/12/2026"},
          {"FV12/12/2026 oraz FV13/12/2026", "FV 12/12/2026"},
          {"FV 12.12.2026", "FV 12/12/2026"},
          {"zapłata za 12/12/2026", "FV 12/12/2026"},
          {"FV 012/12/2026", "FV 12/12/2026"},
          {"FV 12/12/2026", "FV 0012/12/2026"},
          {"FV 12/12/20 26 usługi", "FV 12/12/2026"},
          {"Faktura VAT nr 12/12/2026", "FV 12/12/2026"},
          {"faktura 12/2026", "FV 12/2026"},
          {"FV 12", "12"},
          {"zapłata 1234567", "1234567"},
          {"zapłata 345/2026", "345/2026"},
          {"KZ/01/05/2026 catering", "KZ/1/05/2026"},
          {"KZ/77/2026", "FV/KZ/77/2026"},
          {"/VAT/23,00/IDC/1234567890/INV/FV 77/2026/TXT/usługi", "FV 77/2026"},
          {"/VAT/23,00/IDC/1234567890/INV/77/2026/TXT/usługi", "77/2026"},
          {"FV 123 456", "FV 123456"},
          {"000123", "000123"}
        ] do
      assert {title, number, InvoiceNumber.named?(title, number, nil)} == {title, number, true}

      assert {title, number, InvoiceNumber.another_named?(title, number, nil)} ==
               {title, number, false}
    end
  end

  test "a date, a month, a quantity, a longer number or another document does not name it" do
    for {title, number} <- [
          {nil, "FV 12/12/2026"},
          {"zapłata", nil},
          {"zapłata", "brak"},
          {"abonament 12.12.2026", "12"},
          {"abonament 12.12.2026", "FV 12/12/2026"},
          {"abonament 12 miesięcy", "12"},
          {"abonament 12/2026", "FV 12/2026"},
          {"abonament 12.2026", "12/2026"},
          {"FV 11/1/2026", "FV 1/2026"},
          {"FV 11/1/2026", "1/2026"},
          {"umowa nr 77/2026", "FV 77/2026"},
          {"KOR/77/2026", "FV 77/2026"},
          {"zamówienie nr 123456", "FV 123456"},
          {"razem 123 456 PLN", "FV 123456"},
          {"FV 77/2026/B", "FV 77/2026"},
          {"faktura VAT 23 % za usługi", "FV 23"},
          {"faktura VAT 23%", "FV 23"}
        ] do
      assert {title, number, InvoiceNumber.named?(title, number, nil)} == {title, number, false}
    end
  end

  test "tells a title with the number of another invoice from one that says something else" do
    for {title, number, another?} <- [
          {"FV 13/12/2026", "FV 12/12/2026", true},
          {"Faktura nr 13/12/2026", "FV 12/12/2026", true},
          {"FV 13", "FV 12/12/2026", true},
          {"KZ/02/05/2026", "KZ/01/05/2026", true},
          {"faktura 11/2026", "FV 12/2026", true},
          {"zapłata 78/2026", "77/2026", true},
          {"zapłata 02/12/2026", "FV 01/12/2026", true},
          {"KZ/78/2026", "FV/KZ/77/2026", true},
          {"FV 77/2026/B", "FV 77/2026/A", true},
          {"FV 1000", "FV 999", true},
          {"zapłata za usługi", "FV 12/12/2026", false},
          {"FV 13/12/2026", nil, false},
          # What the invoice is for, when it was issued, the customer's number and the VAT rate.
          {"faktura 11/2026", "FV 55/12/2026", false},
          {"faktura 15.12.2026", "FV 55/12/2026", false},
          {"faktura 500600700", "FV 55/12/2026", false},
          {"faktura VAT 23%", "FV 55/12/2026", false}
        ] do
      assert {title, number, InvoiceNumber.another_named?(title, number, nil)} ==
               {title, number, another?}
    end
  end

  test "reads KSeF numbers, also broken by a bank, and does not take their parts for numbers" do
    assert InvoiceNumber.named?(
             "1234567890-20260101-0A7B3C 9D1E2F-4A",
             "FV 12/2026",
             @ksef_number
           )

    refute InvoiceNumber.named?(@ksef_number, "7", nil)
    assert InvoiceNumber.another_named?(@ksef_number, "FV 12/2026", nil)

    assert InvoiceNumber.another_named?(
             "1234567890-20260101-0A7B3C 9D1E2A-4A",
             "FV 12/2026",
             @ksef_number
           )

    refute InvoiceNumber.another_named?("#{@ksef_number} FV 12/2026", "FV 12/2026", nil)
  end

  test "reads KSeF numbers without hyphens or with one more, and takes no bank account for one" do
    # No "F" before a digit, which would read as the number after a word for an invoice.
    ksef_number = "1234567890-20260101-0A7B3C9D1E2B-4A"
    without_hyphens = String.replace(ksef_number, "-", "")

    for written <- [
          without_hyphens,
          String.downcase(without_hyphens),
          without_hyphens <> "PLN",
          "1234567890-20260101-0A7B3C-9D1E2B-4A"
        ] do
      title = "Zapłata #{written}"

      assert {title, InvoiceNumber.another_named?(title, "FV 12/2026", @ksef_number)} ==
               {title, true}

      assert {title, InvoiceNumber.another_named?(title, "FV 12/2026", ksef_number)} ==
               {title, false}
    end

    for account <- ["PL61109010140000071219812874", "PL61 1090 1014 0000 0712 1981 2874"] do
      assert {account, InvoiceNumber.another_named?(account, "FV 12/2026", @ksef_number)} ==
               {account, false}
    end
  end

  test "the title proposed to a buyer names only its invoice, also cut to what a bank takes" do
    other_ksef_number = "1234567890-20260101-0A7B3C9D1E2A-4A"

    for number <- ["FV 12/12/2026", String.duplicate("SERIA/", 20) <> "12/12/2026"] do
      title = TransferTitle.build(@ksef_number, number)

      assert String.length(title) <= 140
      assert InvoiceNumber.named?(title, number, @ksef_number)
      refute InvoiceNumber.another_named?(title, number, @ksef_number)

      refute InvoiceNumber.named?(title, "FV 13/12/2026", other_ksef_number)
      assert InvoiceNumber.another_named?(title, "FV 13/12/2026", other_ksef_number)
    end
  end
end
