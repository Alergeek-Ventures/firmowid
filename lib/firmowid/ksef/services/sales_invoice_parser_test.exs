defmodule Firmowid.Ksef.Services.SalesInvoiceParserTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.Ksef.KsefTestHelpers

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Ksef.Services.InvoiceRenderer
  alias Firmowid.Ksef.Services.SalesInvoiceImport
  alias Firmowid.Ksef.Services.SalesInvoiceParser
  alias Firmowid.Scope

  setup_all do
    %{model: compile_ksef_schema!()}
  end

  setup do
    %{org_id: Firmowid.AccountsFixtures.user_fixture().member.organization_id}
  end

  # Invoices rendered by Firmowid stand in for any FA(3) issuer: parsing must give back what was rendered.
  test "reads back a company invoice with several VAT rates", %{org_id: org_id} do
    invoice = build_multi_rate_invoice(org_id: org_id)

    assert {:ok, attrs} = invoice |> render() |> SalesInvoiceParser.parse()

    assert Map.take(attrs, document_fields()) == Map.take(invoice, document_fields())
    assert attrs.ksef_invoice_kind == :vat
    assert attrs.buyer_type == :company
    assert attrs.buyer_full_name == invoice.buyer_full_name
    assert items(attrs) == items(invoice)
  end

  test "reads back EU VAT and reverse charge buyers", %{org_id: org_id} do
    for invoice <- [
          build_eu_vat_invoice(org_id: org_id),
          build_reverse_charge_invoice(org_id: org_id)
        ] do
      assert {:ok, attrs} = invoice |> render() |> SalesInvoiceParser.parse()

      assert Map.take(attrs, [:buyer_id, :buyer_country, :is_reverse_charge, :currency]) ==
               Map.take(invoice, [:buyer_id, :buyer_country, :is_reverse_charge, :currency])

      assert items(attrs) == items(invoice)
    end
  end

  test "reads back a Greek buyer, whose EU code (EL) differs from its ISO code (GR)",
       %{model: model, org_id: org_id} do
    invoice =
      [org_id: org_id]
      |> build_eu_vat_invoice()
      |> Ash.Seed.update!(%{
        buyer_country: "EL",
        buyer_id: "123456789",
        buyer_is_different_mail_address: true,
        buyer_mail_address: "Odos Testou 1, 10431 Athina",
        buyer_mail_country: "EL"
      })
      |> renderable()

    xml = render(invoice)

    assert xml =~ ~r{<KodUE>EL</KodUE>.*<KodKraju>GR</KodKraju>}s
    assert :ok = validate_xml(xml, model)

    assert {:ok,
            %{
              buyer_country: "EL",
              buyer_id: "123456789",
              buyer_mail_country: "EL",
              buyer_address_country: nil
            }} = SalesInvoiceParser.parse(xml)
  end

  test "reads a Polish NIP buyer whose address is abroad", %{org_id: org_id} do
    invoice =
      [org_id: org_id]
      |> build_domestic_invoice()
      |> Ash.Seed.update!(%{
        buyer_address: "Teststrasse 1, 10115 Berlin",
        buyer_address_country: "DE"
      })
      |> renderable()

    xml = render(invoice)

    assert xml =~ ~r{<NIP>9876543210</NIP>.*<KodKraju>DE</KodKraju>}s

    assert {:ok, %{buyer_id: "9876543210", buyer_country: "PL", buyer_address_country: "DE"}} =
             SalesInvoiceParser.parse(xml)
  end

  test "reads an EU VAT number with the address in another country", %{org_id: org_id} do
    invoice =
      [org_id: org_id]
      |> build_eu_vat_invoice()
      |> Ash.Seed.update!(%{
        buyer_country: "DE",
        buyer_id: "123456789",
        buyer_address: "ul. Testowa 3, 00-003 Warszawa",
        buyer_address_country: "PL"
      })
      |> renderable()

    xml = render(invoice)

    assert xml =~ ~r{<KodUE>DE</KodUE>.*<KodKraju>PL</KodKraju>}s

    assert {:ok, %{buyer_id: "123456789", buyer_country: "DE", buyer_address_country: "PL"}} =
             SalesInvoiceParser.parse(xml)
  end

  # The importer's generic tax ID and counterparty checks must accept the document as it stands.
  test "imports a Polish NIP buyer whose address is abroad", %{org_id: org_id} do
    invoice =
      [org_id: org_id]
      |> build_domestic_invoice()
      |> Ash.Seed.update!(%{
        buyer_address: "Teststrasse 1, 10115 Berlin",
        buyer_address_country: "DE"
      })
      |> renderable()

    xml = render(invoice)
    ksef_number = "#{invoice.seller_nip}-20260115-ABCDEF123456-AB"
    importer = Firmowid.AccountsFixtures.admin_fixture()
    importer_scope = %Scope{actor: importer, tenant: importer.member.organization_id}

    assert %{created: 1} =
             SalesInvoiceImport.import_package(
               %{ksef_number => %{"permanentStorageDate" => "2026-01-15T10:00:00Z"}},
               [{"#{ksef_number}.xml", xml}],
               importer_scope
             )

    assert [imported] = Invoicing.list_sales_invoices!(scope: importer_scope)
    assert imported.buyer_country == "PL"
    assert imported.buyer_address_country == "DE"
    assert imported.buyer_address == "Teststrasse 1, 10115 Berlin"
  end

  # Another issuer may identify an EU company by its country's tax ID (KodKraju+NrID) rather than
  # an EU VAT number, which Firmowid would derive from the country, so the import marks it.
  test "imports an EU company identified by another tax ID and corrects it with the same NrID", %{
    model: model,
    org_id: org_id
  } do
    importer = Firmowid.AccountsFixtures.admin_fixture()
    scope = %Scope{actor: importer, tenant: importer.member.organization_id}
    Firmowid.InvoicingFixtures.connect_ksef!(importer.member.organization_id)

    invoice =
      [org_id: org_id]
      |> build_eu_vat_invoice()
      |> Ash.Seed.update!(%{buyer_country: "CZ", buyer_id: "12345678"})
      |> renderable()

    xml =
      invoice
      |> render()
      |> String.replace(
        "<KodUE>CZ</KodUE><NrVatUE>12345678</NrVatUE>",
        "<KodKraju>CZ</KodKraju><NrID>12345678</NrID>"
      )

    assert :ok = validate_xml(xml, model)
    ksef_number = "#{invoice.seller_nip}-20260115-ABCDEF123456-AB"

    assert %{created: 1} =
             SalesInvoiceImport.import_package(
               %{ksef_number => %{"permanentStorageDate" => "2026-01-15T10:00:00Z"}},
               [{"#{ksef_number}.xml", xml}],
               scope
             )

    assert [imported] = Invoicing.list_sales_invoices!(scope: scope, load: [:sales_invoice_items])
    assert %{buyer_country: "CZ", buyer_id: "12345678", buyer_other_tax_id: true} = imported

    correction =
      Oban.Testing.with_testing_mode(:manual, fn ->
        Invoicing.correct_sales_invoice!(
          %{
            original_invoice_id: imported.id,
            invoice_number: "FK/1/2026",
            buyer_address: "Nová 2, 110 00 Praha",
            sales_invoice_items:
              Enum.map(
                imported.sales_invoice_items,
                &Map.take(&1, [:name, :quantity, :unit, :unit_price, :vat_rate])
              )
          },
          scope: scope
        )
      end)

    assert correction.buyer_other_tax_id
    correction_xml = correction |> renderable() |> render()

    # Both the buyer and the buyer before the correction (Podmiot2K) keep the NrID.
    assert [_buyer, _before] =
             Regex.scan(~r"<KodKraju>CZ</KodKraju><NrID>12345678</NrID>", correction_xml)

    refute correction_xml =~ "NrVatUE"
    assert :ok = validate_xml(correction_xml, model)
  end

  test "keeps the other tax ID mark off a buyer other than a company in another EU country", %{
    org_id: org_id
  } do
    for {invoice, change} <- [
          {build_domestic_invoice(org_id: org_id), %{}},
          {build_eu_vat_invoice(org_id: org_id), %{buyer_id: nil}},
          {build_eu_vat_invoice(org_id: org_id), %{buyer_type: :individual}}
        ] do
      assert_raise Ash.Error.Invalid, fn ->
        Ash.Seed.update!(invoice, Map.put(change, :buyer_other_tax_id, true))
      end
    end
  end

  test "reads the split payment marker", %{org_id: org_id} do
    xml =
      [buyer_name: "Acme Sp. z o.o.", org_id: org_id]
      |> build_domestic_invoice()
      |> render()
      |> String.replace("<P_18A>2</P_18A>", "<P_18A>1</P_18A>")

    assert {:ok, %{split_payment: true}} = SalesInvoiceParser.parse(xml)
  end

  test "reads back the bank's own account marker", %{model: model, org_id: org_id} do
    invoice =
      [org_id: org_id]
      |> build_domestic_invoice()
      |> Ash.Seed.update!(%{seller_account_own_bank: 2})
      |> renderable()

    xml = render(invoice)

    assert xml =~
             ~r{<NrRB>12345678901234567890123456</NrRB>\s*<RachunekWlasnyBanku>2</RachunekWlasnyBanku>}

    assert :ok = validate_xml(xml, model)
    assert {:ok, %{seller_account_own_bank: 2}} = SalesInvoiceParser.parse(xml)
  end

  test "reads another payment method from its description", %{org_id: org_id} do
    xml =
      [buyer_name: "Acme Sp. z o.o.", org_id: org_id]
      |> build_domestic_invoice()
      |> render()
      |> String.replace(
        ~r/<FormaPlatnosci>6<\/FormaPlatnosci>/,
        "<PlatnoscInna>1</PlatnoscInna><OpisPlatnosci>Przekaz pocztowy</OpisPlatnosci>"
      )

    assert {:ok, %{payment_method: nil, payment_description: "Przekaz pocztowy"}} =
             SalesInvoiceParser.parse(xml)
  end

  test "preserves line discounts and exact unit prices below the grosz", %{org_id: org_id} do
    invoice = build_domestic_invoice(org_id: org_id, items: 2)
    [discounted, precise] = invoice.sales_invoice_items
    Ash.Seed.update!(discounted, %{discount: Decimal.new("10.00")})
    Ash.Seed.update!(precise, %{unit_price: Decimal.new("0.33330000")})
    invoice = renderable(invoice)
    xml = render(invoice)

    assert xml =~ ~r/<P_9A>100\.00<\/P_9A>\s*<P_10>10\.00<\/P_10>\s*<P_11>90\.00<\/P_11>/
    assert xml =~ ~r/<P_9A>0\.3333<\/P_9A>\s*<P_11>0\.33<\/P_11>/
    assert {:ok, attrs} = SalesInvoiceParser.parse(xml)
    assert items(attrs) == items(invoice)

    with_optional_amounts =
      String.replace(
        xml,
        ~r/<P_9A>0\.3333<\/P_9A>\s*<P_11>0\.33<\/P_11>/,
        "<P_9A>0.3333</P_9A><P_9B>0.409959</P_9B><P_11>0.33</P_11><P_11A>0.41</P_11A>"
      )

    assert {:ok, optional_amounts} = SalesInvoiceParser.parse(with_optional_amounts)
    assert items(optional_amounts) == items(invoice)

    derived_xml = String.replace(xml, ~r/<P_9A>[^<]+<\/P_9A>\s*/, "")
    assert {:ok, derived} = SalesInvoiceParser.parse(derived_xml)
    assert [first, second] = derived.sales_invoice_items
    assert Decimal.equal?(first.unit_price, Decimal.new("100.00"))
    assert Decimal.equal?(first.discount, Decimal.new("10.00"))
    # The original sub-grosz price is absent, so P_11 is the only available price basis.
    assert Decimal.equal?(second.unit_price, Decimal.new("0.33"))

    # A line's stated net is the one it shows, even when its price does not give it.
    mismatched_xml = String.replace(xml, "<P_11>0.33</P_11>", "<P_11>0.34</P_11>")

    assert {:ok, mismatched} = SalesInvoiceParser.parse(mismatched_xml)
    assert [_, %{unit_price: price, stated_net_value: net}] = mismatched.sales_invoice_items
    assert Decimal.equal?(price, Decimal.new("0.3333"))
    assert Decimal.equal?(net, Decimal.new("0.34"))

    # Only amounts that do not add up cannot be stored.
    contradicting =
      String.replace(
        mismatched_xml,
        "<P_11>0.34</P_11>",
        "<P_11>0.34</P_11><P_11A>0.41</P_11A><P_11Vat>0.08</P_11Vat>"
      )

    assert {:error, {:unsupported, "line amounts do not add up"}} =
             SalesInvoiceParser.parse(contradicting)
  end

  test "derives a unit price to 8 decimal places from a net that the quantity does not divide", %{
    org_id: org_id
  } do
    xml =
      [org_id: org_id]
      |> build_domestic_invoice()
      |> render()
      |> String.replace(~r/<P_9A>[^<]+<\/P_9A>\s*/, "")

    thirds =
      xml
      |> String.replace(~r/<P_8B>[^<]+<\/P_8B>/, "<P_8B>3</P_8B>")
      |> String.replace(~r/<P_11>[^<]+<\/P_11>/, "<P_11>100.00</P_11>")

    assert {:ok, %{sales_invoice_items: [item]}} = SalesInvoiceParser.parse(thirds)
    assert Decimal.equal?(item.unit_price, Decimal.new("33.33333334"))
    assert Decimal.equal?(item.stated_net_value, Decimal.new("100.00"))

    # No price of 8 decimal places gives this net either, and the line keeps the one it states;
    # the document's totals decide whether the invoice reproduces it.
    tiny =
      xml
      |> String.replace(~r/<P_8B>[^<]+<\/P_8B>/, "<P_8B>1000000000</P_8B>")
      |> String.replace(~r/<P_11>[^<]+<\/P_11>/, "<P_11>1.00</P_11>")

    assert {:ok, %{sales_invoice_items: [item]}} = SalesInvoiceParser.parse(tiny)
    assert Decimal.equal?(item.unit_price, Decimal.new("0.00000001"))
    assert Decimal.equal?(item.stated_net_value, Decimal.new("1.00"))
  end

  test "takes the sale date its lines state when they all agree", %{model: model, org_id: org_id} do
    xml =
      [org_id: org_id, items: 2]
      |> build_domestic_invoice()
      |> render()
      |> String.replace(~r/<P_6>[^<]+<\/P_6>/, "")
      |> String.replace("<P_7>", "<P_6A>2026-01-10</P_6A><P_7>")

    assert :ok = validate_xml(xml, model)
    assert {:ok, %{sale_date: ~D[2026-01-10]}} = SalesInvoiceParser.parse(xml)

    # A line without a date of its own is sold on the issue date, which differs.
    one_dated = String.replace(xml, "<P_6A>2026-01-10</P_6A>", "", global: false)

    assert {:error, {:unsupported, "different per-line sale dates (P_6A)"}} =
             SalesInvoiceParser.parse(one_dated)

    # A common date (P_6) other than the lines' contradicts them.
    contradicting = String.replace(xml, ~r/(<\/P_2>)/, "\\1<P_6>2026-01-05</P_6>")

    assert {:error, {:unsupported, "different per-line sale dates (P_6A)"}} =
             SalesInvoiceParser.parse(contradicting)
  end

  test "takes a correction's sale date from its lines after it", %{org_id: org_id} do
    xml =
      [org_id: org_id]
      |> build_domestic_invoice()
      |> simulate_ksef_submission(with_ksef_number: true)
      |> build_correction_invoice()
      |> render()
      |> String.replace(~r/<P_6>[^<]+<\/P_6>/, "")
      |> String.replace("<P_7>", "<P_6A>2026-01-10</P_6A><P_7>")
      |> String.replace(
        ~r/<P_6A>2026-01-10<\/P_6A>(?=(?:(?!<\/FaWiersz>).)*<StanPrzed>1)/s,
        "<P_6A>2026-01-05</P_6A>"
      )

    assert xml =~ "<P_6A>2026-01-05</P_6A>"
    assert {:ok, %{sale_date: ~D[2026-01-10]}} = SalesInvoiceParser.parse(xml)
  end

  test "keeps the amounts a line states, which its price does not give", %{org_id: org_id} do
    invoice = build_domestic_invoice(org_id: org_id)
    [item] = invoice.sales_invoice_items
    Ash.Seed.update!(item, %{quantity: Decimal.new("1.5"), unit_price: Decimal.new("1.23")})

    # 1.5 × 1.23 is 1.845, which an outside issuer states as a net of 1.85 and the VAT of that
    # net, 0.43, so its gross is 2.28; Firmowid's own renderer rounds the net to 1.85 as well.
    xml =
      invoice
      |> renderable()
      |> render()

    assert xml =~ "<P_11>1.85</P_11>"
    assert {:ok, %{sales_invoice_items: [parsed]}} = SalesInvoiceParser.parse(xml)
    assert Decimal.equal?(parsed.unit_price, Decimal.new("1.23"))
    assert Decimal.equal?(parsed.stated_net_value, Decimal.new("1.85"))

    # A document that states the line's VAT and gross too shows those.
    issuer_amounts =
      String.replace(
        xml,
        "<P_11>1.85</P_11>",
        "<P_11>1.85</P_11><P_11A>2.28</P_11A><P_11Vat>0.43</P_11Vat>"
      )

    assert {:ok, %{sales_invoice_items: [parsed]}} = SalesInvoiceParser.parse(issuer_amounts)
    assert Decimal.equal?(parsed.stated_vat_value, Decimal.new("0.43"))
    assert Decimal.equal?(parsed.stated_gross_value, Decimal.new("2.28"))
  end

  test "keeps a gross-priced line's stated VAT and gross", %{org_id: org_id} do
    invoice = build_domestic_invoice(org_id: org_id)
    [item] = invoice.sales_invoice_items
    Ash.Seed.update!(item, %{quantity: Decimal.new("1"), unit_price: Decimal.new("0.85")})
    xml = invoice |> renderable() |> render()

    # The VAT of a gross of 1.04 at 23% is 0.19, leaving a net of 0.85, whose VAT Firmowid makes
    # 0.20.
    gross_priced =
      xml
      |> String.replace(
        "<P_11>0.85</P_11>",
        "<P_11>0.85</P_11><P_11A>1.04</P_11A><P_11Vat>0.19</P_11Vat>"
      )
      |> String.replace("<P_14_1>0.20</P_14_1>", "<P_14_1>0.19</P_14_1>")
      |> String.replace("<P_15>1.05</P_15>", "<P_15>1.04</P_15>")

    assert gross_priced =~ "<P_14_1>0.19</P_14_1>"
    assert gross_priced =~ "<P_15>1.04</P_15>"

    assert {:ok, %{sales_invoice_items: [parsed]}} = SalesInvoiceParser.parse(gross_priced)
    assert Decimal.equal?(parsed.unit_price, Decimal.new("0.85"))
    assert Decimal.equal?(parsed.stated_vat_value, Decimal.new("0.19"))
    assert Decimal.equal?(parsed.stated_gross_value, Decimal.new("1.04"))

    contradictory_vat =
      String.replace(gross_priced, "<P_11Vat>0.19</P_11Vat>", "<P_11Vat>0.25</P_11Vat>")

    assert {:error, {:unsupported, "line amounts do not add up"}} =
             SalesInvoiceParser.parse(contradictory_vat)

    # Without a price or a net of its own, the line's price is the net its gross and VAT state.
    amounts_only =
      Regex.replace(~r/<FaWiersz>(?:(?!<\/FaWiersz>).)*<\/FaWiersz>/s, gross_priced, fn row ->
        row
        |> then(&Regex.replace(~r/<P_9A>[^<]+<\/P_9A>/, &1, ""))
        |> then(&Regex.replace(~r/<P_11>[^<]+<\/P_11>/, &1, ""))
      end)

    assert {:ok, %{sales_invoice_items: [parsed]}} = SalesInvoiceParser.parse(amounts_only)
    assert is_nil(parsed.stated_net_value)
    assert Decimal.equal?(parsed.unit_price, Decimal.new("0.85"))
  end

  test "takes the discount of a line priced in gross as gross", %{org_id: org_id} do
    xml =
      [org_id: org_id]
      |> build_domestic_invoice()
      |> render()

    # A gross unit price of 123.00 less 12.30, stated with and without the net value it leaves.
    for {amounts, stated_net} <- [
          {"<P_9B>123.00</P_9B><P_10>12.30</P_10><P_11A>110.70</P_11A>", nil},
          {"<P_9B>123.00</P_9B><P_10>12.30</P_10><P_11>90.00</P_11><P_11A>110.70</P_11A>", "90.00"},
          # 10.50 of 123.00 has no exact net, which must not show in the price.
          {"<P_9B>123.00</P_9B><P_10>10.50</P_10><P_11A>112.50</P_11A>", nil},
          {"<P_9B>123.00</P_9B><P_10>0.00</P_10><P_11A>123.00</P_11A>", nil},
          # Half a unit doubles what rounding the net discount would leave out of the price.
          {"<P_8B>0.5</P_8B><P_9B>123.00</P_9B><P_10>10.50</P_10><P_11A>51.00</P_11A>", nil}
        ] do
      row = ~r/<P_8B>[^<]+<\/P_8B>\s*<P_9A>[^<]+<\/P_9A>\s*<P_11>[^<]+<\/P_11>/
      amounts = if amounts =~ "<P_8B>", do: amounts, else: "<P_8B>1</P_8B>" <> amounts
      document = String.replace(xml, row, amounts)
      assert document =~ amounts

      assert {:ok, %{sales_invoice_items: [item]}} = SalesInvoiceParser.parse(document)
      assert Decimal.equal?(item.unit_price, 100)
      assert item.stated_net_value == (stated_net && Decimal.new(stated_net))
      # The edit form shows the discount as it prints.
      refute to_string(item.discount) =~ "E"
    end
  end

  test "rounds the derived price of a discounted line away from zero, and no stated one", %{
    org_id: org_id
  } do
    xml = [org_id: org_id] |> build_domestic_invoice() |> render()

    # Two equal lines each, so that the last pair's VAT, 0.19 a line, is rounded per line.
    prices =
      for {amounts, vat} <- [
            {"<P_8B>1</P_8B><P_9B>-123.00</P_9B><P_10>-10.50</P_10><P_11A>-112.50</P_11A>", "-42.07"},
            {"<P_8B>1</P_8B><P_9B>1.00</P_9B><P_10>0.00</P_10><P_11A>1.00</P_11A>", "0.37"},
            # Without a discount, a price derived from a net value is rounded up, whatever its sign.
            {"<P_8B>3</P_8B><P_11>-10.00</P_11>", "-4.60"},
            {"<P_8B>3</P_8B><P_10>0.00</P_10><P_11>-10.00</P_11>", "-4.60"},
            {"<P_8B>3</P_8B><P_10>0.00</P_10><P_11>10.00</P_11>", "4.60"},
            {"<P_8B>1</P_8B><P_9A>1.81300814</P_9A><P_10>1.00</P_10><P_11A>1.00</P_11A>", "0.38"}
          ] do
        line =
          "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>A</P_7><P_8A>szt.</P_8A>" <>
            amounts <> "<P_12>23</P_12></FaWiersz>"

        document =
          xml
          |> String.replace(~r/<FaWiersz>.*<\/FaWiersz>/s, line <> line)
          |> String.replace(~r/<P_14_1>[^<]+/, "<P_14_1>#{vat}")
          |> String.replace(~r/<P_15>[^<]+/, "<P_15>2.00")

        assert {:ok, %{sales_invoice_items: [item, _same]}} = SalesInvoiceParser.parse(document)
        to_string(item.unit_price)
      end

    assert prices ==
             [
               "-100.00000000",
               "0.81300813",
               "-3.33333333",
               "-3.33333333",
               "3.33333334",
               "1.81300814"
             ]
  end

  test "reads a line of no quantity and no value, such as a correction removes", %{org_id: org_id} do
    xml =
      [org_id: org_id]
      |> build_domestic_invoice()
      |> render()
      |> String.replace(~r/<P_9A>[^<]+<\/P_9A>\s*/, "")
      |> String.replace(~r/<P_8B>[^<]+<\/P_8B>/, "<P_8B>0</P_8B>")

    worthless = String.replace(xml, ~r/<P_11>[^<]+<\/P_11>/, "<P_11>0.00</P_11>")

    assert {:ok, %{sales_invoice_items: [%{unit_price: price}]}} =
             SalesInvoiceParser.parse(worthless)

    assert Decimal.equal?(price, 0)

    assert {:error, {:unsupported, "line with zero quantity"}} = SalesInvoiceParser.parse(xml)

    discounted =
      String.replace(xml, ~r/<P_11>[^<]+<\/P_11>/, "<P_10>10.00</P_10><P_11>-10.00</P_11>")

    assert {:error, {:unsupported, "line with zero quantity"}} =
             SalesInvoiceParser.parse(discounted)
  end

  # 1.25 x 23/123 is 0.2337, so two such lines state 0.46 only when the VAT of each is rounded.
  test "reads a gross-priced line of no quantity beside lines whose VAT is rounded", %{
    org_id: org_id
  } do
    line = fn quantity, gross ->
      "<FaWiersz><NrWierszaFa>1</NrWierszaFa><P_7>A</P_7><P_8A>szt.</P_8A><P_8B>#{quantity}</P_8B>" <>
        "<P_9B>1.25</P_9B><P_11A>#{gross}</P_11A><P_12>23</P_12></FaWiersz>"
    end

    document = fn empty_line_gross ->
      [org_id: org_id]
      |> build_domestic_invoice()
      |> render()
      |> String.replace(
        ~r/<FaWiersz>.*<\/FaWiersz>/s,
        line.(1, "1.25") <> line.(1, "1.25") <> line.(0, empty_line_gross)
      )
      |> replace_amounts(%{"P_13_1" => "2.04", "P_14_1" => "0.46", "P_15" => "2.50"})
    end

    assert {:ok, %{sales_invoice_items: items}} = SalesInvoiceParser.parse(document.("0.00"))

    assert Enum.map(items, &Decimal.to_string(Decimal.round(&1.unit_price, 2))) == [
             "1.02",
             "1.02",
             "0.00"
           ]

    assert Enum.map(items, &Decimal.to_string(Decimal.round(&1.stated_vat_value, 2))) == [
             "0.23",
             "0.23",
             "0.00"
           ]

    assert {:error, {:unsupported, "line with zero quantity"}} =
             SalesInvoiceParser.parse(document.("1.25"))
  end

  test "reads a Polish buyer without a tax ID as an individual", %{org_id: org_id} do
    invoice = build_no_id_invoice(org_id: org_id)

    assert {:ok, attrs} = invoice |> render() |> SalesInvoiceParser.parse()

    assert %{
             buyer_type: :individual,
             buyer_id: nil,
             buyer_given_name: "Jan",
             buyer_surname: "Kowalski"
           } = attrs
  end

  test "keeps the corrected state of a correction and its original's KSeF number", %{
    org_id: org_id
  } do
    original =
      simulate_ksef_submission(build_domestic_invoice(org_id: org_id), with_ksef_number: true)

    correction = build_correction_invoice(original)

    assert {:ok, attrs} = correction |> render() |> SalesInvoiceParser.parse()

    assert attrs.ksef_invoice_kind == :kor
    assert attrs.corrected_invoice_ksef_number == original.ksef_number
    assert items(attrs) == items(correction)

    # Each line listed before the correction, which the import matches to the state it corrects.
    assert [%{net: net, vat_rate: "23", name: name, quantity: quantity, unit_price: price}] =
             attrs.corrected_lines

    [before_line] = original.sales_invoice_items

    assert Decimal.equal?(net, before_line.net_value)
    assert name == before_line.name
    assert Decimal.equal?(quantity, before_line.quantity)
    assert Decimal.equal?(price, before_line.unit_price)
  end

  test "rejects a correction whose line before it states amounts that do not add up", %{
    org_id: org_id
  } do
    original =
      simulate_ksef_submission(build_domestic_invoice(org_id: org_id), with_ksef_number: true)

    xml = original |> build_correction_invoice() |> render()

    # The line listed before the correction states a VAT of its own, which contradicts its net
    # and gross, so the state it corrects cannot be read either.
    bad =
      Regex.replace(
        ~r/<FaWiersz>(?:(?!<\/FaWiersz>).)*<StanPrzed>1<\/StanPrzed>(?:(?!<\/FaWiersz>).)*<\/FaWiersz>/s,
        xml,
        fn row ->
          Regex.replace(
            ~r/<P_11>([^<]+)<\/P_11>/,
            row,
            "<P_11>\\1</P_11><P_11A>123.00</P_11A><P_11Vat>1.00</P_11Vat>"
          )
        end
      )

    assert {:error, {:unsupported, "line amounts do not add up"}} = SalesInvoiceParser.parse(bad)
  end

  test "reads a collective correction's invoices and gives it a line per rate group", %{
    org_id: org_id
  } do
    original =
      simulate_ksef_submission(build_domestic_invoice(org_id: org_id), with_ksef_number: true)

    xml = original |> build_correction_invoice() |> render()

    xml =
      Regex.replace(~r/<DaneFaKorygowanej>.*?<\/DaneFaKorygowanej>/s, xml, fn _match ->
        Enum.map_join(["KSEF-A", "KSEF-B", "KSEF-C"], fn number ->
          "<DaneFaKorygowanej><DataWystFaKorygowanej>2026-01-15</DataWystFaKorygowanej>" <>
            "<NrFaKorygowanej>FV/1</NrFaKorygowanej><NrKSeF>1</NrKSeF>" <>
            "<NrKSeFFaKorygowanej>#{number}</NrKSeFFaKorygowanej></DaneFaKorygowanej>"
        end)
      end)

    xml = Regex.replace(~r/<FaWiersz>.*?<\/FaWiersz>/s, xml, "")
    xml = Regex.replace(~r/<P_13_1>[^<]*<\/P_13_1>/, xml, "<P_13_1>-100.00</P_13_1>")
    xml = Regex.replace(~r/<P_14_1>[^<]*<\/P_14_1>/, xml, "<P_14_1>-23.00</P_14_1>")
    xml = Regex.replace(~r/<P_15>[^<]*<\/P_15>/, xml, "<P_15>-123.00</P_15>")

    assert {:ok, attrs} = SalesInvoiceParser.parse(xml)

    assert attrs.corrected_invoice_count == 3
    assert attrs.corrected_invoice_ksef_numbers == ["KSEF-A", "KSEF-B", "KSEF-C"]
    assert is_nil(attrs.corrected_invoice_ksef_number)
    assert is_nil(attrs.corrected_lines)

    assert [%{unit_price: price, quantity: quantity, vat_rate: "23"}] = attrs.sales_invoice_items
    assert Decimal.equal?(price, Decimal.new("-100.00"))
    assert Decimal.equal?(quantity, Decimal.new(1))

    assert %{net_groups: [%{net: net} | _], groups: [%{vat: vat} | _]} = attrs.ksef_vat
    assert Decimal.equal?(net, Decimal.new("-100.00"))
    assert Decimal.equal?(vat, Decimal.new("-23.00"))
  end

  test "reads a correction of an invoice issued outside KSeF by rate group", %{org_id: org_id} do
    original =
      simulate_ksef_submission(build_domestic_invoice(org_id: org_id), with_ksef_number: true)

    # Its one line goes from 100.00 to 80.00, so the document states a change of -20.00 net,
    # -4.60 VAT and -24.60 gross.
    xml =
      original
      |> build_correction_invoice(
        items: [
          %{
            name: "Usluga programistyczna",
            quantity: Decimal.new(1),
            unit: "szt.",
            unit_price: Decimal.new("80.00"),
            vat_rate: "23"
          }
        ]
      )
      |> render()

    # The correction lists the state before it, which no invoice in Firmowid can supply; the
    # document states the change it makes per VAT rate group instead.
    assert xml =~ "<StanPrzed>"

    outside_ksef =
      Regex.replace(~r/<DaneFaKorygowanej>.*?<\/DaneFaKorygowanej>/s, xml, fn _match ->
        "<DaneFaKorygowanej><DataWystFaKorygowanej>2026-01-15</DataWystFaKorygowanej>" <>
          "<NrFaKorygowanej>FV/POZA-KSEF/1</NrFaKorygowanej><NrKSeFN>1</NrKSeFN>" <>
          "</DaneFaKorygowanej>"
      end)

    assert {:ok, attrs} = SalesInvoiceParser.parse(outside_ksef)

    assert attrs.corrected_invoice_count == 1
    assert attrs.corrected_invoice_ksef_numbers == []
    assert is_nil(attrs.corrected_invoice_ksef_number)
    # Nothing in Firmowid links the correction to its corrected invoice, so it keeps its number
    # and date itself.
    assert attrs.corrected_invoice_number == "FV/POZA-KSEF/1"
    assert attrs.corrected_invoice_date == ~D[2026-01-15]
    assert is_nil(attrs.corrected_lines)
    assert is_nil(attrs.corrected_difference_lines)

    assert [
             %{
               name: "Korekta (stawka 23)",
               vat_rate: "23",
               quantity: quantity,
               unit_price: price,
               stated_net_value: net,
               stated_vat_value: vat
             }
           ] = attrs.sales_invoice_items

    assert Decimal.equal?(quantity, 1)
    assert Decimal.equal?(price, Decimal.new("-20.00"))
    assert Decimal.equal?(net, Decimal.new("-20.00"))
    assert Decimal.equal?(vat, Decimal.new("-4.60"))
    assert Decimal.equal?(attrs.ksef_gross_total, Decimal.new("-24.60"))
  end

  test "states a corrected invoice number and the seller's former data before the footer", %{
    model: model,
    org_id: org_id
  } do
    original =
      simulate_ksef_submission(build_domestic_invoice(org_id: org_id), with_ksef_number: true)

    wrong_number = original.invoice_number

    xml =
      original
      |> build_correction_invoice()
      |> render()
      |> String.replace(
        "</DaneFaKorygowanej>",
        "</DaneFaKorygowanej><NrFaKorygowany>FV/2/2026</NrFaKorygowany>" <>
          "<Podmiot1K><DaneIdentyfikacyjne><NIP>5260250274</NIP><Nazwa>Acme Jan Kowalski</Nazwa></DaneIdentyfikacyjne>" <>
          "<Adres><KodKraju>DE</KodKraju><AdresL1>Musterstr. 1, 10115 Berlin</AdresL1><GLN>1234567890128</GLN></Adres></Podmiot1K>"
      )
      |> String.replace(~r{<Stopka>.*</Stopka>}s, "")
      |> String.replace(
        "</Faktura>",
        "<Stopka><Informacje><StopkaFaktury>Termin 14 dni.</StopkaFaktury></Informacje></Stopka></Faktura>"
      )

    assert :ok = validate_xml(xml, model)
    assert {:ok, attrs} = SalesInvoiceParser.parse(xml)

    assert attrs.invoice_note ==
             "Korekta numeru faktury korygowanej: było #{wrong_number}, powinno być FV/2/2026.\n" <>
               "Dane sprzedawcy przed korektą: Acme Jan Kowalski, NIP 5260250274, Musterstr. 1, 10115 Berlin, DE, GLN 1234567890128.\n\n" <>
               "Termin 14 dni."
  end

  test "reads a zero correction of an invoice issued outside KSeF by its lines' rates", %{
    org_id: org_id
  } do
    original =
      [org_id: org_id, vat_rate: "8"]
      |> build_domestic_invoice()
      |> simulate_ksef_submission(with_ksef_number: true)

    zero_outside_ksef =
      original
      |> build_correction_invoice(
        items: [
          %{
            name: "Usluga programistyczna",
            quantity: Decimal.new(1),
            unit: "szt.",
            unit_price: Decimal.new("80.00"),
            vat_rate: "22"
          },
          %{
            name: "Usluga programistyczna",
            quantity: Decimal.new(1),
            unit: "szt.",
            unit_price: Decimal.new("0.00"),
            vat_rate: "23"
          }
        ]
      )
      |> render()
      |> then(fn xml ->
        Regex.replace(~r/<DaneFaKorygowanej>.*?<\/DaneFaKorygowanej>/s, xml, fn _match ->
          "<DaneFaKorygowanej><DataWystFaKorygowanej>2026-01-15</DataWystFaKorygowanej>" <>
            "<NrFaKorygowanej>FV/POZA-KSEF/1</NrFaKorygowanej><NrKSeFN>1</NrKSeFN>" <>
            "</DaneFaKorygowanej>"
        end)
      end)
      # A correction that corrects no amount states neither net values nor VAT, only its line
      # rates, so it names no P_13_x or P_14_x group.
      |> then(&Regex.replace(~r{\s*<P_13_\w+>[^<]*</P_13_\w+>}, &1, ""))
      |> then(&Regex.replace(~r{\s*<P_14_\w+>[^<]*</P_14_\w+>}, &1, ""))
      |> replace_amounts(%{"P_11" => "0.00", "P_11Vat" => "0.00", "P_15" => "0.00"})

    assert {:ok, attrs} = SalesInvoiceParser.parse(zero_outside_ksef)

    # The document names no group with an amount, so its lines' rates give the one zero line: its
    # state before the correction (8%) is not its state after it, and 22% and 23% are one group.
    assert [
             %{
               name: "Korekta (stawka 23)",
               vat_rate: "23",
               unit_price: price,
               quantity: quantity,
               stated_net_value: net,
               stated_vat_value: vat
             }
           ] = attrs.sales_invoice_items

    assert Decimal.equal?(price, 0)
    assert Decimal.equal?(quantity, 1)
    assert Decimal.equal?(net, 0)
    assert Decimal.equal?(vat, 0)
    assert Decimal.equal?(attrs.ksef_gross_total, 0)
  end

  test "converts a correction of an invoice issued outside KSeF at the rate its own PLN VAT states",
       %{
         org_id: org_id
       } do
    original =
      simulate_ksef_submission(build_domestic_invoice(org_id: org_id), with_ksef_number: true)

    xml =
      original
      |> build_correction_invoice(
        items: [
          %{
            name: "Usluga programistyczna",
            quantity: Decimal.new(1),
            unit: "szt.",
            unit_price: Decimal.new("80.00"),
            vat_rate: "23"
          }
        ]
      )
      |> render()
      |> then(
        &Regex.replace(~r/<DaneFaKorygowanej>.*?<\/DaneFaKorygowanej>/s, &1, fn _match ->
          "<DaneFaKorygowanej><DataWystFaKorygowanej>2026-01-15</DataWystFaKorygowanej>" <>
            "<NrFaKorygowanej>FV/POZA-KSEF/1</NrFaKorygowanej><NrKSeFN>1</NrKSeFN>" <>
            "</DaneFaKorygowanej>"
        end)
      )
      |> replace_amounts(%{"KodWaluty" => "EUR"})
      # Its VAT in PLN (P_14_1W) is the change of -4.60 EUR at 4.30. No corrected invoice holds
      # the rate, so the document's own PLN VAT is the only one to convert at.
      |> String.replace("</P_14_1>", "</P_14_1><P_14_1W>-19.78</P_14_1W>", global: false)

    assert {:ok, attrs} = SalesInvoiceParser.parse(xml)

    assert attrs.currency == "EUR"
    assert attrs.stated_vat_pln == %{P_14_1: Decimal.new("-19.78")}

    assert [%{currency_rate: currency_rate, stated_net_value: net, stated_vat_value: vat}] =
             attrs.sales_invoice_items

    assert Decimal.equal?(currency_rate, Decimal.new("4.3"))
    assert Decimal.equal?(net, Decimal.new("-20.00"))
    assert Decimal.equal?(vat, Decimal.new("-4.60"))
  end

  test "tells a correction's complete state after it from its differences", %{org_id: org_id} do
    original =
      simulate_ksef_submission(build_domestic_invoice(org_id: org_id), with_ksef_number: true)

    # Its one line goes from 100.00 to 80.00, so the document's P_13_1, P_14_1 and P_15 state a
    # change of -20.00, -4.60 and -24.60.
    xml =
      original
      |> build_correction_invoice(
        items: [
          %{
            name: "Usluga programistyczna",
            quantity: Decimal.new(1),
            unit: "szt.",
            unit_price: Decimal.new("80.00"),
            vat_rate: "23"
          }
        ]
      )
      |> render()

    # Stating the whole line it leaves after the correction makes it the complete state after it.
    restated =
      Regex.replace(
        ~r/<FaWiersz>(?:(?!<\/FaWiersz>).)*<StanPrzed>1<\/StanPrzed>\s*<\/FaWiersz>/s,
        xml,
        ""
      )

    assert restated =~ "<FaWiersz>"
    refute restated =~ "<StanPrzed>"

    assert {:ok, attrs} = SalesInvoiceParser.parse(restated)
    assert is_nil(attrs.corrected_lines)
    assert is_nil(attrs.corrected_difference_lines)

    assert [%{name: "Usluga programistyczna", quantity: quantity, unit_price: price}] =
             attrs.sales_invoice_items

    assert Decimal.equal?(quantity, 1)
    assert Decimal.equal?(price, Decimal.new("80.00"))

    # Stating 20.00 less instead, the same way, makes the line the difference it states.
    differences =
      Regex.replace(
        ~r/<FaWiersz>.*<\/FaWiersz>/s,
        xml,
        """
        <FaWiersz>
          <NrWierszaFa>1</NrWierszaFa>
          <P_7>Usluga programistyczna</P_7>
          <P_8A>szt.</P_8A>
          <P_8B>0</P_8B>
          <P_9A>-20.00</P_9A>
          <P_11>-20.00</P_11>
          <P_12>23</P_12>
        </FaWiersz>
        """
      )

    assert {:ok, attrs} = SalesInvoiceParser.parse(differences)
    assert is_nil(attrs.sales_invoice_items)
    assert is_nil(attrs.corrected_lines)

    assert [%{net: net, vat_rate: "23", quantity: quantity, unit_price: price}] =
             attrs.corrected_difference_lines

    assert Decimal.equal?(net, Decimal.new("-20.00"))
    assert Decimal.equal?(quantity, 0)
    assert Decimal.equal?(price, Decimal.new("-20.00"))
  end

  test "reads a correction of the buyer's name, which lists no lines", %{org_id: org_id} do
    original =
      simulate_ksef_submission(build_domestic_invoice(org_id: org_id), with_ksef_number: true)

    unchanged =
      Enum.map(
        original.sales_invoice_items,
        &Map.take(&1, [:name, :quantity, :unit, :unit_price, :vat_rate])
      )

    correction =
      original
      |> build_correction_invoice(items: unchanged)
      |> Ash.Seed.update!(%{buyer_full_name: "Nowy Kupiec S.A."})

    xml = render(correction)
    refute xml =~ "<FaWiersz>"
    assert xml =~ "<Podmiot2K>"

    assert {:ok, attrs} = SalesInvoiceParser.parse(xml)
    assert attrs.ksef_invoice_kind == :kor
    assert attrs.buyer_full_name == "Nowy Kupiec S.A."
    assert is_nil(attrs.sales_invoice_items)
    assert is_nil(attrs.corrected_lines)
  end

  test "reads back GTU, annex 15, related parties and receipt invoice markers",
       %{model: model, org_id: org_id} do
    invoice = build_domestic_invoice(org_id: org_id, items: 2)
    [marked, plain] = invoice.sales_invoice_items
    Ash.Seed.update!(marked, %{gtu: "GTU_12", annex_15: true})
    Ash.Seed.update!(plain, %{annex_15: false})

    invoice =
      invoice
      |> Ash.Seed.update!(%{related_parties: true, receipt_invoice: true})
      |> Ash.load!([sales_invoice_items: [:net_value, :vat_value, :gross_value]],
        actor: %Firmowid.SystemActor{org_id: org_id, role: :sales_invoice_processor},
        tenant: org_id
      )

    xml = render(invoice)

    assert xml =~ ~r{<P_12_Zal_15>1</P_12_Zal_15>\s*<GTU>GTU_12</GTU>}
    assert :ok = validate_xml(xml, model)

    assert {:ok, attrs} = SalesInvoiceParser.parse(xml)

    assert %{related_parties: true, receipt_invoice: true} = attrs

    assert [
             %{gtu: "GTU_12", annex_15: true},
             %{gtu: nil, annex_15: false}
           ] = attrs.sales_invoice_items
  end

  test "reads back an advance invoice for the whole order it was paid", %{org_id: org_id} do
    xml =
      [org_id: org_id, items: 2]
      |> build_domestic_invoice()
      |> Ash.Seed.update!(%{ksef_invoice_kind: :advance})
      |> render()

    # A payment of the whole order: the invoice states the order in Zamowienie, not its own lines.
    assert xml =~ ~r/<RodzajFaktury>\s*ZAL\s*<\/RodzajFaktury>/
    assert xml =~ "<Zamowienie>"
    refute xml =~ "<FaWiersz>"

    assert {:ok, attrs} = SalesInvoiceParser.parse(xml)

    assert attrs.ksef_invoice_kind == :advance
    assert attrs.invoice_type == :poland
    assert attrs.sale_date == ~D[2026-01-15]
    assert Decimal.equal?(attrs.ksef_gross_total, Decimal.new("246.00"))

    assert [
             %{
               name: "Usluga programistyczna 1",
               quantity: quantity,
               unit_price: price,
               vat_rate: "23",
               stated_net_value: stated_net,
               stated_vat_value: stated_vat
             },
             %{name: "Usluga programistyczna 2"}
           ] = attrs.sales_invoice_items

    assert Decimal.equal?(quantity, 1)
    assert Decimal.equal?(price, Decimal.new("100.00"))
    assert Decimal.equal?(stated_net, Decimal.new("100.00"))
    assert Decimal.equal?(stated_vat, Decimal.new("23.00"))
  end

  test "reads an advance invoice for part of an order by rate group", %{org_id: org_id} do
    xml =
      [org_id: org_id]
      |> build_domestic_invoice()
      |> Ash.Seed.update!(%{ksef_invoice_kind: :advance})
      |> render()
      |> replace_amounts(%{"P_13_1" => "40.02", "P_14_1" => "9.21", "P_15" => "49.23"})

    # The order is larger than the payment, so the invoice's lines state the advance by rate group,
    # with the amounts of the groups themselves: their VAT need not be the rate's share of the net.
    assert {:ok, attrs} = SalesInvoiceParser.parse(xml)

    assert [
             %{
               name: "Zaliczka (stawka 23)",
               quantity: quantity,
               unit_price: price,
               vat_rate: "23",
               stated_net_value: stated_net,
               stated_vat_value: stated_vat
             }
           ] = attrs.sales_invoice_items

    assert Decimal.equal?(quantity, 1)
    assert Decimal.equal?(price, Decimal.new("40.02"))
    assert Decimal.equal?(stated_net, Decimal.new("40.02"))
    assert Decimal.equal?(stated_vat, Decimal.new("9.21"))
    assert Decimal.equal?(attrs.ksef_gross_total, Decimal.new("49.23"))

    assert [%{net_value: net, vat_value: vat, gross_value: gross}] =
             SalesInvoiceItem.amounts(attrs.sales_invoice_items)

    assert Decimal.equal?(net, Decimal.new("40.02"))
    assert Decimal.equal?(vat, Decimal.new("9.21"))
    assert Decimal.equal?(gross, Decimal.new("49.23"))
  end

  test "reads an advance invoice in a foreign currency at the payment's rate", %{org_id: org_id} do
    xml =
      [org_id: org_id]
      |> build_domestic_invoice()
      |> Ash.Seed.update!(%{ksef_invoice_kind: :advance})
      |> render()
      |> replace_amounts(%{
        "KodWaluty" => "EUR",
        "P_13_1" => "40.02",
        "P_14_1" => "9.21",
        "P_15" => "49.23"
      })
      |> String.replace("</P_15>", "</P_15><KursWalutyZ>4.1234</KursWalutyZ>")

    # The payment's rate (KursWalutyZ) is the one the lines of the advance convert at.
    assert {:ok, attrs} = SalesInvoiceParser.parse(xml)
    assert attrs.currency == "EUR"

    assert [%{name: "Zaliczka (stawka 23)", currency_rate: currency_rate}] =
             attrs.sales_invoice_items

    assert Decimal.equal?(currency_rate, Decimal.new("4.1234"))
  end

  test "rejects an advance invoice whose order states an unusable VAT rate", %{org_id: org_id} do
    xml =
      [org_id: org_id]
      |> build_domestic_invoice()
      |> Ash.Seed.update!(%{ksef_invoice_kind: :advance})
      |> render()
      |> replace_amounts(%{"P_12Z" => "25"})

    assert {:error, {:unsupported, "VAT rate " <> _reason}} = SalesInvoiceParser.parse(xml)
  end

  test "reads an advance invoice whose order states only prices", %{org_id: org_id} do
    xml =
      [org_id: org_id]
      |> build_domestic_invoice()
      |> Ash.Seed.update!(%{ksef_invoice_kind: :advance})
      |> render()
      |> remove_elements(["P_11NettoZ", "P_11VatZ"])

    # Without the order's own net and VAT, the amounts its prices give decide, so the lines it lists
    # stay the invoice's lines instead of giving way to one per rate group.
    assert {:ok, attrs} = SalesInvoiceParser.parse(xml)

    assert [
             %{
               name: "Usluga programistyczna",
               quantity: quantity,
               unit_price: price,
               vat_rate: "23"
             }
           ] = attrs.sales_invoice_items

    assert Decimal.equal?(quantity, 1)
    assert Decimal.equal?(price, Decimal.new("100.00"))
    assert Decimal.equal?(attrs.ksef_gross_total, Decimal.new("123.00"))

    assert [%{net_value: net, vat_value: vat}] =
             SalesInvoiceItem.amounts(attrs.sales_invoice_items)

    assert Decimal.equal?(net, Decimal.new("100.00"))
    assert Decimal.equal?(vat, Decimal.new("23.00"))
  end

  test "takes an advance invoice's payment date, and rejects payments on several days", %{
    org_id: org_id
  } do
    xml =
      [org_id: org_id]
      |> build_domestic_invoice()
      |> Ash.Seed.update!(%{ksef_invoice_kind: :advance})
      |> render()

    paid = String.replace(xml, "<Zamowienie>", partial_payment("2026-01-10") <> "<Zamowienie>")

    assert {:ok, %{sale_date: ~D[2026-01-10]}} = SalesInvoiceParser.parse(paid)

    several_days =
      String.replace(
        xml,
        "<Zamowienie>",
        partial_payment("2026-01-10") <> partial_payment("2026-01-12") <> "<Zamowienie>"
      )

    assert {:error, {:unsupported, "payments received on several days (ZaliczkaCzesciowa)"}} =
             SalesInvoiceParser.parse(several_days)
  end

  test "reads a settlement invoice that settles an advance issued in KSeF", %{
    model: model,
    org_id: org_id
  } do
    xml =
      settlement_invoice(
        org_id,
        "<FakturaZaliczkowa><NrKSeFFaZaliczkowej>1234567890-20260115-A1B2C3-D4E5F6-AB</NrKSeFFaZaliczkowej></FakturaZaliczkowa>",
        %{"P_13_1" => "34.96", "P_14_1" => "8.04", "P_15" => "43.00"}
      )

    assert :ok = validate_xml(xml, model)

    # The lines are the whole order, whose gross is 123.00, and the totals the 43.00 left to pay
    # after an advance of 80.00, which the import reduces the lines by.
    assert {:ok, attrs} = SalesInvoiceParser.parse(xml)
    assert attrs.ksef_invoice_kind == :settlement
    assert attrs.advance_invoice_ksef_numbers == ["1234567890-20260115-A1B2C3-D4E5F6-AB"]
    assert Decimal.equal?(attrs.ksef_gross_total, Decimal.new("43.00"))

    assert [
             %{
               name: "Usluga programistyczna",
               quantity: quantity,
               unit_price: price,
               vat_rate: "23",
               stated_net_value: stated_net,
               stated_vat_value: nil
             }
           ] = attrs.sales_invoice_items

    assert Decimal.equal?(quantity, 1)
    assert Decimal.equal?(price, Decimal.new("100.00"))
    assert Decimal.equal?(stated_net, Decimal.new("100.00"))

    assert [%{net_value: net, vat_value: vat, gross_value: gross}] =
             SalesInvoiceItem.amounts(attrs.sales_invoice_items)

    assert Decimal.equal?(net, Decimal.new("100.00"))
    assert Decimal.equal?(vat, Decimal.new("23.00"))
    assert Decimal.equal?(gross, Decimal.new("123.00"))
  end

  test "reads a settlement invoice that settles an advance issued outside KSeF by rate group", %{
    model: model,
    org_id: org_id
  } do
    xml =
      org_id
      |> settlement_invoice(
        "<FakturaZaliczkowa><NrKSeFZN>1</NrKSeFZN><NrFaZaliczkowej>ZAL/1/2026</NrFaZaliczkowej></FakturaZaliczkowa>",
        %{"P_13_1" => "34.96", "P_14_1" => "8.04", "P_15" => "43.00"}
      )
      |> String.replace(
        "<Informacje>",
        "<Informacje><StopkaFaktury>Termin 14 dni.</StopkaFaktury></Informacje>" <>
          "<Informacje><StopkaFaktury>Zapraszamy ponownie.</StopkaFaktury>"
      )

    assert :ok = validate_xml(xml, model)

    # The order cannot be reconciled with what is left to pay, so the lines are that amount by rate
    # group, and the invoice names the advance it settles.
    assert {:ok, attrs} = SalesInvoiceParser.parse(xml)
    assert attrs.advance_invoice_ksef_numbers == []
    assert Decimal.equal?(attrs.ksef_gross_total, Decimal.new("43.00"))

    assert attrs.invoice_note ==
             "Rozliczenie faktur zaliczkowych nr ZAL/1/2026.\n\nTermin 14 dni.\nZapraszamy ponownie."

    assert [
             %{
               name: "Pozostała część zamówienia (stawka 23)",
               quantity: quantity,
               vat_rate: "23",
               stated_net_value: stated_net,
               stated_vat_value: stated_vat
             }
           ] = attrs.sales_invoice_items

    assert Decimal.equal?(quantity, 1)
    assert Decimal.equal?(stated_net, Decimal.new("34.96"))
    assert Decimal.equal?(stated_vat, Decimal.new("8.04"))

    # Fully advanced, it states nothing left to pay and keeps a zero line for the order's rate.
    paid =
      replace_amounts(xml, %{"P_13_1" => "0.00", "P_14_1" => "0.00", "P_15" => "0.00"})

    assert {:ok, attrs} = SalesInvoiceParser.parse(paid)
    assert Decimal.equal?(attrs.ksef_gross_total, Decimal.new("0.00"))

    assert [
             %{
               name: "Pozostała część zamówienia (stawka 23)",
               unit_price: price,
               stated_net_value: stated_net,
               stated_vat_value: stated_vat
             }
           ] = attrs.sales_invoice_items

    assert Decimal.equal?(price, 0)
    assert Decimal.equal?(stated_net, 0)
    assert Decimal.equal?(stated_vat, 0)
  end

  test "reads a settlement invoice that names no advance and states the remainder", %{
    org_id: org_id
  } do
    xml =
      settlement_invoice(
        org_id,
        "",
        %{"P_13_1" => "34.96", "P_14_1" => "8.04", "P_15" => "43.00"}
      )

    # Its lines are the whole order, which exceeds what it states, so the lines are the remainder.
    assert {:ok, attrs} = SalesInvoiceParser.parse(xml)
    assert Decimal.equal?(attrs.ksef_gross_total, Decimal.new("43.00"))

    assert [
             %{
               name: "Pozostała część zamówienia (stawka 23)",
               stated_net_value: stated_net,
               stated_vat_value: stated_vat
             }
           ] = attrs.sales_invoice_items

    assert Decimal.equal?(stated_net, Decimal.new("34.96"))
    assert Decimal.equal?(stated_vat, Decimal.new("8.04"))
  end

  test "rejects a settlement invoice with charges or deductions", %{org_id: org_id} do
    xml =
      org_id
      |> settlement_invoice("", %{})
      |> String.replace(
        "<Platnosc>",
        "<Rozliczenie><Obciazenia><Kwota>10.00</Kwota><Powod>Transport</Powod></Obciazenia></Rozliczenie><Platnosc>"
      )

    assert {:error, {:unsupported, "settlement invoice with charges or deductions (Rozliczenie)"}} =
             SalesInvoiceParser.parse(xml)
  end

  defp render(invoice), do: invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

  # A settlement invoice (art. 106f ust. 3) of the order a rendered invoice states: its lines are the
  # whole order and its totals only what is left to pay after the advances it settles.
  defp settlement_invoice(org_id, advances, amounts) do
    [org_id: org_id]
    |> build_domestic_invoice()
    |> render()
    |> String.replace(
      ~r{<RodzajFaktury>[^<]*</RodzajFaktury>},
      "<RodzajFaktury>ROZ</RodzajFaktury>"
    )
    |> String.replace("<FaWiersz>", advances <> "<FaWiersz>")
    |> replace_amounts(amounts)
  end

  # Leaves out the elements the invoice was rendered with, as another issuer might.
  defp remove_elements(xml, elements) do
    Enum.reduce(elements, xml, fn element, xml ->
      Regex.replace(~r{<#{element}>[^<]*</#{element}>}, xml, "")
    end)
  end

  defp partial_payment(date) do
    "<ZaliczkaCzesciowa><P_6Z>#{date}</P_6Z><P_15Z>123.00</P_15Z></ZaliczkaCzesciowa>"
  end

  # States other amounts than the invoice was rendered with, as another issuer would.
  defp replace_amounts(xml, amounts) do
    Enum.reduce(amounts, xml, fn {element, amount}, xml ->
      Regex.replace(
        ~r{<#{element}>[^<]*</#{element}>},
        xml,
        "<#{element}>#{amount}</#{element}>"
      )
    end)
  end

  defp document_fields do
    [
      :invoice_number,
      :issue_date,
      :sale_date,
      :due_date,
      :currency,
      :payment_method,
      :payment_description,
      :split_payment,
      :seller_nip,
      :seller_display_name,
      :seller_address,
      :seller_account_number,
      :seller_account_swift,
      :buyer_id,
      :buyer_address,
      :buyer_country
    ]
  end

  defp renderable(invoice) do
    Ash.load!(invoice, [sales_invoice_items: [:net_value, :vat_value, :gross_value]],
      actor: %Firmowid.SystemActor{
        org_id: invoice.organization_id,
        role: :sales_invoice_processor
      },
      tenant: invoice.organization_id
    )
  end

  defp items(%{sales_invoice_items: items}) do
    Enum.map(items, fn item ->
      {item.name, item.unit, Decimal.normalize(item.quantity), Decimal.normalize(item.unit_price),
       item.discount && Decimal.normalize(item.discount), item.vat_rate}
    end)
  end
end
