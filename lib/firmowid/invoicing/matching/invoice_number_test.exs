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

  test "a number in the title is an amount only when it equals one and its place tells so" do
    pln = &Money.new!("PLN", &1)
    eur = &Money.new!("EUR", &1)

    for {title, transferred, due, another?} <- [
          # Before a currency, equal to the amount of the transfer or of this invoice.
          {"Payment for invoice, 100 PLN", pln.("-100.00"), pln.("-100.00"), false},
          {"Faktura 100 PLN", pln.("100.00"), pln.("100.00"), false},
          {"Faktura 100 PLN", pln.("100.00"), nil, false},
          {"Faktura 100,00 zł", pln.("100.00"), pln.("100.00"), false},
          {"Faktura 100,- zł", pln.("100.00"), pln.("100.00"), false},
          {"Faktura 100,5 PLN", pln.("100.50"), pln.("100.50"), false},
          {"Faktura 100 PLN 15 dni", pln.("100.00"), pln.("100.00"), false},
          {"Faktura 100 EUR", pln.("430.00"), eur.("100.00"), false},
          {"Faktura 100 €", pln.("430.00"), eur.("100.00"), false},
          {"Faktura 1 234,56 EUR", eur.("1234.56"), eur.("1234.56"), false},
          {"Faktura 1.234,56 PLN", pln.("1234.56"), pln.("1234.56"), false},
          {"Faktura 1,234.56 PLN", pln.("1234.56"), pln.("1234.56"), false},
          # Before a currency, but equal to neither, or to one in another currency.
          {"Faktura 100 PLN", pln.("430.00"), eur.("100.00"), true},
          {"Faktura 100 zł", pln.("430.00"), eur.("100.00"), true},
          {"faktura 1500 zł", pln.("1845.00"), pln.("1845.00"), true},
          {"FV 100 PLN 123,00", pln.("123.00"), pln.("123.00"), true},
          {"Faktura 1500 zł", nil, nil, true},
          # Equal to the amount, but after a word for an invoice.
          {"FV 100", pln.("100.00"), pln.("100.00"), true},
          {"Faktura nr 100", pln.("100.00"), pln.("100.00"), true},
          {"FV 100-A", pln.("100.00"), pln.("100.00"), true},
          {"FV 100A", pln.("100.00"), pln.("100.00"), true},
          {"FV 100.A", pln.("100.00"), pln.("100.00"), true},
          {"FV 100/A", pln.("100.00"), pln.("100.00"), true},
          {"FV 100/2026", pln.("100.00"), pln.("100.00"), true},
          {"FV-100 PLN", pln.("100.00"), pln.("100.00"), true},
          # The number of another invoice beside an amount.
          {"FV 13/2026 100 PLN", pln.("100.00"), pln.("100.00"), true},
          {"Faktura 100 PLN, FV 13/2026", pln.("100.00"), pln.("100.00"), true},
          {"FV 13 100 PLN", pln.("100.00"), pln.("100.00"), true}
        ] do
      assert {title,
              InvoiceNumber.another_named?(title, "FV 12/2026", nil,
                transferred: transferred,
                due: due
              )} ==
               {title, another?}
    end

    # Without a word for an invoice the amount of the transfer needs no currency, unless the
    # seller's own series stands before it.
    for {title, number, another?} <- [
          {"Zapłata 100", "FV 12/2026", false},
          {"Zapłata 100.00", "99.00", false},
          {"Zapłata 101.00", "99.00", true},
          {"KZ 100", "KZ/99", true}
        ] do
      assert {title,
              InvoiceNumber.another_named?(title, number, nil,
                transferred: pln.("100.00"),
                due: nil
              )} ==
               {title, another?}
    end

    # Not an amount either. For "FV 12/2026" it would be the year of the invoice's own number.
    assert InvoiceNumber.another_named?("FV 2026 EUR", "FV 12/2025", nil,
             transferred: eur.("2500.00"),
             due: nil
           )

    # A group of another invoice's number, whatever joins the groups, is no amount.
    for title <- ["FV 12_2026 PLN", "FV\\2026 PLN"] do
      assert {title,
              InvoiceNumber.another_named?(title, "FV 12/2025", nil,
                transferred: pln.("2026.00"),
                due: pln.("2026.00")
              )} == {title, true}
    end

    assert InvoiceNumber.named?("FV 100", "FV 100", nil)

    refute InvoiceNumber.another_named?("FV 100", "FV 100", nil,
             transferred: pln.("100.00"),
             due: nil
           )
  end

  describe "an amount in the title that equals the invoice's own number" do
    @amount Money.new!("PLN", "100.00")

    defp named_beside_amount?(title, number),
      do: InvoiceNumber.named?(title, number, nil, transferred: @amount, due: @amount)

    test "does not name the invoice" do
      for {title, number} <- [
            {"Payment for invoice, 100 PLN", "FV 100"},
            {"Payment for invoice, 100 PLN", "100"},
            {"Faktura 100,00 zł", "FV 100"},
            {"KZ, 100 PLN", "KZ 100"}
          ] do
        assert {title, number, named_beside_amount?(title, number)} == {title, number, false}
      end
    end

    test "is told by a currency sign or code before it" do
      amounts = fn currency ->
        amount = Money.new!(currency, "100.00")
        [transferred: amount, due: amount]
      end

      named =
        for {written, currency} <- [
              {"€100", "EUR"},
              {"$100", "USD"},
              {"£ 100", "GBP"},
              {"PLN 100.00", "PLN"}
            ],
            InvoiceNumber.named?(
              "Payment for invoice, #{written}",
              "FV 100",
              nil,
              amounts.(currency)
            ),
            do: written

      assert named == []

      # The seller's own series is no currency, and an amount in another currency is not a known one.
      assert InvoiceNumber.named?("EUR 100", "EUR 100", nil, amounts.("EUR"))
      assert InvoiceNumber.another_named?("EUR 100", "EUR 99", nil, amounts.("EUR"))
      assert named_beside_amount?("Invoice, €100", "FV 100")
    end

    test "is told by a currency written as a word or far from it" do
      for {currency, titles} <- [
            {"PLN",
             [
               "Faktura 100 złotych",
               "Faktura 100  PLN",
               "Faktura 100.- zł",
               "Faktura 100 zlotych"
             ]},
            {"EUR", ["Faktura 100 euro"]},
            {"USD", ["Faktura 100 dolarów"]}
          ] do
        amount = Money.new!(currency, "100.00")
        named? = &InvoiceNumber.named?(&1, "FV 100", nil, transferred: amount, due: amount)
        assert Enum.filter(titles, named?) == []
      end
    end

    test "is told by a word for a currency in any form" do
      named =
        for {word, currency} <- [
              {"złotówek", "PLN"},
              {"euros", "EUR"},
              {"dollars", "USD"},
              {"dolara", "USD"},
              {"pounds", "GBP"},
              {"funta", "GBP"},
              {"francs", "CHF"},
              {"franka", "CHF"}
            ],
            amount = Money.new!(currency, "100.00"),
            InvoiceNumber.named?("Invoice 100 #{word}", "FV 100", nil,
              transferred: amount,
              due: amount
            ),
            do: word

      assert named == []
    end

    test "is told by less when it may be another invoice's number, so that no wrong link is made" do
      another =
        for {title, currency} <- [
              {"FV 100 Euro-Market", "EUR"},
              {"FV 100 Euro Market", "EUR"},
              {"FV 100 Frank i Syn", "CHF"},
              {"Payment for invoice, €100", "EUR"}
            ],
            amount = Money.new!(currency, "100.00"),
            InvoiceNumber.another_named?(title, "FV 12/2026", nil,
              transferred: amount,
              due: amount
            ),
            do: title

      assert another == [
               "FV 100 Euro-Market",
               "FV 100 Euro Market",
               "FV 100 Frank i Syn",
               "Payment for invoice, €100"
             ]

      assert InvoiceNumber.another_named?("Rest of the invoice, 1230 PLN", "FV 12/2026", nil,
               transferred: @amount,
               due: @amount,
               total: Money.new!("PLN", "1230.00")
             )
    end

    test "is told by its grosze after a word for an invoice, though another invoice's stays a number" do
      titles = ["Payment for invoice, 100,00", "Faktura 100,-", "Faktura 100.-"]
      assert Enum.filter(titles, &named_beside_amount?(&1, "FV 100")) == []

      # In doubt a number of another invoice is worth asking a person about.
      amounts = [transferred: @amount, due: @amount]

      assert Enum.reject(titles, &InvoiceNumber.another_named?(&1, "FV 12/2026", nil, amounts)) ==
               []

      refute InvoiceNumber.named?("Faktura 100,00", "FV 100", nil,
               transferred: Money.new!("PLN", "123.00"),
               due: @amount
             )
    end

    test "is not looked for in a run of digits longer than any amount" do
      assert named_beside_amount?("FV 100 ref " <> String.duplicate("7", 36), "FV 100")
    end

    test "leaves the number the title also gives outside the amount" do
      for title <- ["FV 100, 100 PLN", "100 PLN za FV 100", "FV 100 kwota 100,00 zł"],
          do: assert({title, named_beside_amount?(title, "FV 100")} == {title, true})
    end

    test "leaves a short number after a word for an invoice, and one with its year" do
      for {title, number} <- [
            {"FV 100", "FV 100"},
            {"Faktura nr 100", "FV 100"},
            {"FV 100/2026 100 PLN", "FV 100/2026"}
          ],
          do: assert({title, named_beside_amount?(title, number)} == {title, true})

      # A number before a currency that equals no known amount stays a number.
      assert InvoiceNumber.named?("FV 100 PLN 123,00", "FV 100", nil,
               transferred: Money.new!("PLN", "123.00"),
               due: Money.new!("PLN", "123.00")
             )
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
