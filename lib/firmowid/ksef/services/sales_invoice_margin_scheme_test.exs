defmodule Firmowid.Ksef.Services.SalesInvoiceMarginSchemeTest do
  @moduledoc """
  The import of sales invoices under the VAT margin scheme. The documents are made up and valid against
  the FA(3) schema.
  """
  use Firmowid.DataCase, async: true

  import Firmowid.Ksef.KsefTestHelpers, only: [compile_ksef_schema!: 0, validate_xml: 2]
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Ksef.Services.SalesInvoiceImport
  alias Firmowid.Scope
  alias FirmowidUI.Invoicing.Components.SalesInvoice, as: Document

  @original "7191575524-20261201-010020000001-A1"
  @correction "7191575524-20261202-010020000002-B2"
  @later_correction "7191575524-20261203-010020000003-C3"

  @schemes [
    {"P_PMarzy_2", :travel_agency, "procedura marży dla biur podróży"},
    {"P_PMarzy_3_1", :used_goods, "procedura marży - towary używane"},
    {"P_PMarzy_3_2", :works_of_art, "procedura marży - dzieła sztuki"},
    {"P_PMarzy_3_3", :collectibles, "procedura marży - przedmioty kolekcjonerskie i antyki"}
  ]

  setup_all do
    %{model: compile_ksef_schema!()}
  end

  setup do
    user = Firmowid.AccountsFixtures.admin_fixture()
    %{scope: %Scope{actor: user, tenant: user.member.organization_id}}
  end

  for {element, scheme, text} <- @schemes do
    describe "#{element}" do
      test "is imported with its gross amount and shown without VAT", %{
        scope: scope,
        model: model
      } do
        xml =
          invoice_xml(unquote(element),
            totals: "<P_13_11>1230.00</P_13_11>",
            gross: "1230.00",
            rows: gross_row("1230.00")
          )

        assert :ok = validate_xml(xml, model)

        assert %{created: 1, skipped: []} = import_documents([{@original, xml}], scope)

        invoice = imported(@original, scope)
        assert invoice.margin_scheme == unquote(scheme)
        assert invoice.amount == Money.new(:PLN, "1230.00")
        assert Decimal.equal?(invoice.vat_value, 0)
        assert [%{vat_rate: nil} = item] = invoice.sales_invoice_items
        assert Decimal.equal?(item.unit_price, "1230.00")
        assert Decimal.equal?(item.gross_value, "1230.00")

        refute invoice.is_correctable
        refute invoice.is_cancellable
        refute invoice.is_editable

        html = document(invoice)
        assert html =~ unquote(text)
        assert html =~ "1230,00"
        refute html =~ ~r/vat|netto/i
      end

      test "is corrected by a document that repeats the state before it", %{
        scope: scope,
        model: model
      } do
        original =
          invoice_xml(unquote(element),
            totals: "<P_13_11>1230.00</P_13_11>",
            gross: "1230.00",
            rows: gross_row("1230.00")
          )

        correction =
          invoice_xml(unquote(element),
            corrects: @original,
            totals: "<P_13_11>-230.00</P_13_11>",
            gross: "-230.00",
            rows: gross_row("1230.00", before?: true) <> gross_row("1000.00")
          )

        assert :ok = validate_xml(correction, model)

        assert %{created: 2, skipped: []} =
                 import_documents([{@original, original}, {@correction, correction}], scope)

        assert imported(@original, scope).effective_amount == Money.new(:PLN, "1000.00")

        invoice = imported(@correction, scope)
        assert invoice.margin_scheme == unquote(scheme)
        assert invoice.amount == Money.new(:PLN, "1000.00")
        refute invoice.is_editable

        html = document(invoice, imported(@original, scope))
        assert html =~ unquote(text)
        refute html =~ ~r/vat|netto/i
      end
    end
  end

  test "a correction may state only its differences, or no change of the amount", %{
    scope: scope,
    model: model
  } do
    original =
      invoice_xml("P_PMarzy_2",
        totals: "<P_13_11>1230.00</P_13_11>",
        gross: "1230.00",
        rows: gross_row("1230.00")
      )

    differences =
      invoice_xml("P_PMarzy_2",
        corrects: @original,
        totals: "<P_13_11>-230.00</P_13_11>",
        gross: "-230.00",
        rows: gross_row("-230.00")
      )

    without_lines =
      invoice_xml("P_PMarzy_2",
        corrects: @original,
        totals: "<P_13_11>0.00</P_13_11>",
        gross: "0.00",
        rows: ""
      )

    for xml <- [differences, without_lines], do: assert(:ok = validate_xml(xml, model))

    assert %{created: 2, skipped: []} =
             import_documents([{@original, original}, {@correction, differences}], scope)

    assert imported(@original, scope).effective_amount == Money.new(:PLN, "1000.00")

    assert %{created: 1, skipped: []} =
             import_documents([{@later_correction, without_lines}], scope)

    assert imported(@original, scope).effective_amount == Money.new(:PLN, "1000.00")
    assert imported(@later_correction, scope).margin_scheme == :travel_agency
  end

  test "imports a correction of an invoice issued outside KSeF", %{scope: scope, model: model} do
    xml =
      invoice_xml("P_PMarzy_3_2",
        corrects: :outside_ksef,
        totals: "<P_13_11>-230.00</P_13_11>",
        gross: "-230.00",
        rows: gross_row("1230.00", before?: true) <> gross_row("1000.00")
      )

    assert :ok = validate_xml(xml, model)
    assert %{created: 1, skipped: []} = import_documents([{@correction, xml}], scope)

    invoice = imported(@correction, scope)
    assert invoice.margin_scheme == :works_of_art
    assert invoice.amount == Money.new(:PLN, "-230.00")
    assert [%{vat_rate: nil}] = invoice.sales_invoice_items
    refute document(invoice) =~ ~r/vat|netto/i
  end

  # Issuers state the gross amount where they can: FA(3) requires neither P_9B, P_11A, P_12 nor P_13_11.
  test "reads the gross amount wherever the document states it", %{scope: scope, model: model} do
    rows = %{
      "KSEF-NET-FIELDS" => "<P_9A>1230.00</P_9A><P_11>1230.00</P_11>",
      "KSEF-RATE" => "<P_9B>1230.00</P_9B><P_11A>1230.00</P_11A><P_12>zw</P_12>",
      "KSEF-VALUE" => "<P_11A>1230.00</P_11A>",
      "KSEF-NET-AND-VAT" => "<P_9A>1000.00</P_9A><P_11>1000.00</P_11><P_11Vat>230.00</P_11Vat>"
    }

    documents =
      for {ksef_number, amounts} <- rows do
        totals = if ksef_number == "KSEF-VALUE", do: "", else: "<P_13_11>1230.00</P_13_11>"

        {ksef_number, invoice_xml("P_PMarzy_3_1", totals: totals, gross: "1230.00", rows: row(amounts))}
      end

    for {_ksef_number, xml} <- documents, do: assert(:ok = validate_xml(xml, model))

    assert %{created: 4, skipped: []} = import_documents(documents, scope)

    for {ksef_number, _xml} <- documents do
      invoice = imported(ksef_number, scope)
      assert invoice.amount == Money.new(:PLN, "1230.00")
      assert [%{vat_rate: nil} = item] = invoice.sales_invoice_items
      assert Decimal.equal?(item.unit_price, "1230.00")
    end
  end

  test "keeps the VAT of other lines on the same invoice", %{scope: scope, model: model} do
    xml =
      invoice_xml("P_PMarzy_2",
        totals: "<P_13_1>100.00</P_13_1><P_14_1>23.00</P_14_1><P_13_11>1000.00</P_13_11>",
        gross: "1123.00",
        rows:
          row("<P_9B>1000.00</P_9B><P_11A>1000.00</P_11A><P_12>zw</P_12>") <>
            row("<P_9A>100.00</P_9A><P_11>100.00</P_11><P_12>23</P_12>")
      )

    rated = "<P_9A>100.00</P_9A><P_11>100.00</P_11><P_12>23</P_12>"

    # It changes the sale under the scheme alone and repeats the other one.
    correction =
      invoice_xml("P_PMarzy_2",
        corrects: @original,
        totals: "<P_13_1>0.00</P_13_1><P_14_1>0.00</P_14_1><P_13_11>-100.00</P_13_11>",
        gross: "-100.00",
        rows:
          gross_row("1000.00", before?: true) <>
            row(rated, "<StanPrzed>1</StanPrzed>") <> gross_row("900.00") <> row(rated)
      )

    for document <- [xml, correction], do: assert(:ok = validate_xml(document, model))

    assert %{created: 2, skipped: []} =
             import_documents([{@original, xml}, {@correction, correction}], scope)

    assert imported(@original, scope).effective_amount == Money.new(:PLN, "1023.00")

    invoice = imported(@original, scope)
    assert invoice.amount == Money.new(:PLN, "1123.00")
    assert Decimal.equal?(invoice.vat_value, "23.00")
    assert Enum.map(invoice.sales_invoice_items, & &1.vat_rate) == [nil, "23"]

    html = document(invoice)
    assert html =~ "Faktura VAT"
    assert html =~ "procedura marży dla biur podróży"
  end

  test "a line without a VAT rate gets none only under the scheme", %{scope: scope} do
    original =
      ordinary_xml(
        totals: "<P_13_1>100.00</P_13_1><P_14_1>23.00</P_14_1>",
        gross: "123.00",
        rows: row("<P_9A>100.00</P_9A><P_11>100.00</P_11><P_12>23</P_12>")
      )

    correction =
      ordinary_xml(
        corrects: @original,
        totals: "",
        gross: "50.00",
        rows: row("<P_9A>50.00</P_9A><P_11>50.00</P_11>")
      )

    assert %{created: 1, skipped: [%{ksef_number: @correction}]} =
             import_documents([{@original, original}, {@correction, correction}], scope)
  end

  test "skips a document whose lines do not add up to P_13_11", %{scope: scope} do
    xml =
      invoice_xml("P_PMarzy_2",
        totals: "<P_13_11>1230.00</P_13_11>",
        gross: "1230.00",
        rows: gross_row("1000.00")
      )

    assert %{created: 0, skipped: [%{ksef_number: @original}]} =
             import_documents([{@original, xml}], scope)
  end

  test "is not copied to a new invoice, which would charge VAT on its gross prices", %{
    scope: scope
  } do
    xml =
      invoice_xml("P_PMarzy_2",
        totals: "<P_13_11>1230.00</P_13_11>",
        gross: "1230.00",
        rows: gross_row("1230.00")
      )

    import_documents([{@original, xml}], scope)

    assert {:error, error} =
             Firmowid.Invoicing.Services.SalesInvoiceCopy.source(
               imported(@original, scope).id,
               scope
             )

    assert Exception.message(error) =~ "margin scheme"
  end

  test "an unsupported document is new only to the first import that skips it", %{scope: scope} do
    xml =
      "P_PMarzy_2"
      |> invoice_xml(
        totals: "<P_13_11>1230.00</P_13_11>",
        gross: "1230.00",
        rows: gross_row("1230.00")
      )
      |> String.replace("<P_17>2</P_17>", "<P_17>1</P_17>")

    documents = [{@original, xml}]

    assert %{skipped: [%{ksef_number: @original}], newly_skipped: [%{ksef_number: @original}]} =
             import_documents(documents, scope)

    assert %{skipped: [%{ksef_number: @original}], newly_skipped: []} =
             import_documents(documents, scope)
  end

  defp import_documents(documents, scope) do
    # KSeF stores them in the order of their numbers.
    metadata =
      documents
      |> Enum.sort()
      |> Enum.with_index()
      |> Map.new(fn {{ksef_number, _xml}, minute} ->
        day = if ksef_number == @later_correction, do: "03", else: "02"
        {ksef_number, %{"permanentStorageDate" => "2026-12-#{day}T10:0#{minute}:00Z"}}
      end)

    SalesInvoiceImport.import_package(
      metadata,
      Enum.map(documents, fn {ksef_number, xml} -> {ksef_number <> ".xml", xml} end),
      scope
    )
  end

  defp imported(ksef_number, scope) do
    %{documents: true}
    |> Invoicing.list_sales_invoices!(
      scope: scope,
      load: [
        :amount,
        :effective_amount,
        :net_value,
        :vat_value,
        :is_correctable,
        :is_cancellable,
        :is_editable,
        :third_parties,
        :settlement_entries,
        :corrected_invoice,
        sales_invoice_items: [:net_value, :vat_value, :gross_value]
      ]
    )
    |> Enum.find(&(&1.ksef_number == ksef_number))
  end

  defp document(%SalesInvoice{} = invoice, reference \\ nil) do
    (&Document.sales_invoice/1)
    |> render_component(%{
      sales_invoice: invoice,
      reference_invoice: reference,
      show_vat: true,
      firmowid_branding: false
    })
    |> String.replace(~r/<[^>]*>/, " ")
    |> String.replace(~r/[\s\x{a0}\x{202f}]+/u, " ")
    |> String.replace(~r/(\d) (?=\d{3},)/, "\\1")
  end

  defp gross_row(amount, opts \\ []) do
    row(
      "<P_9B>#{amount}</P_9B><P_11A>#{amount}</P_11A>",
      if(opts[:before?], do: "<StanPrzed>1</StanPrzed>", else: "")
    )
  end

  defp row(amounts, before \\ "") do
    """
    <FaWiersz>
      <NrWierszaFa>1</NrWierszaFa><P_7>Przykładowa sprzedaż</P_7><P_8A>szt.</P_8A><P_8B>1</P_8B>
      #{amounts}#{before}
    </FaWiersz>
    """
  end

  defp ordinary_xml(opts) do
    "P_PMarzy_2"
    |> invoice_xml(opts)
    |> String.replace(~r{<PMarzy>.*</PMarzy>}, "<PMarzy><P_PMarzyN>1</P_PMarzyN></PMarzy>")
  end

  defp invoice_xml(element, opts) do
    corrects = opts[:corrects]

    correction =
      if corrects do
        """
        <PrzyczynaKorekty>Zmiana ceny</PrzyczynaKorekty>
        <DaneFaKorygowanej>
          <DataWystFaKorygowanej>2026-12-01</DataWystFaKorygowanej>
          <NrFaKorygowanej>M/1</NrFaKorygowanej>
          #{if corrects == :outside_ksef, do: "<NrKSeFN>1</NrKSeFN>", else: "<NrKSeF>1</NrKSeF><NrKSeFFaKorygowanej>#{corrects}</NrKSeFFaKorygowanej>"}
        </DaneFaKorygowanej>
        """
      end

    """
    <?xml version="1.0" encoding="UTF-8"?>
    <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
      <Naglowek>
        <KodFormularza kodSystemowy="FA (3)" wersjaSchemy="1-0E">FA</KodFormularza>
        <WariantFormularza>3</WariantFormularza>
        <DataWytworzeniaFa>2026-12-01T10:00:00Z</DataWytworzeniaFa>
      </Naglowek>
      <Podmiot1>
        <DaneIdentyfikacyjne><NIP>7191575524</NIP><Nazwa>Acme Sp. z o.o.</Nazwa></DaneIdentyfikacyjne>
        <Adres><KodKraju>PL</KodKraju><AdresL1>ul. Testowa 1, 00-001 Warszawa</AdresL1></Adres>
      </Podmiot1>
      <Podmiot2>
        <DaneIdentyfikacyjne><NIP>5260250274</NIP><Nazwa>Kupiec Sp. z o.o.</Nazwa></DaneIdentyfikacyjne>
        <Adres><KodKraju>PL</KodKraju><AdresL1>ul. Kupiecka 2, 00-002 Warszawa</AdresL1></Adres>
        <JST>2</JST>
        <GV>2</GV>
      </Podmiot2>
      <Fa>
        <KodWaluty>PLN</KodWaluty>
        <P_1>2026-12-01</P_1>
        <P_2>M/#{System.unique_integer([:positive])}</P_2>
        <P_6>2026-12-01</P_6>
        #{opts[:totals]}
        <P_15>#{opts[:gross]}</P_15>
        <Adnotacje>
          <P_16>2</P_16>
          <P_17>2</P_17>
          <P_18>2</P_18>
          <P_18A>2</P_18A>
          <Zwolnienie><P_19N>1</P_19N></Zwolnienie>
          <NoweSrodkiTransportu><P_22N>1</P_22N></NoweSrodkiTransportu>
          <P_23>2</P_23>
          <PMarzy><P_PMarzy>1</P_PMarzy><#{element}>1</#{element}></PMarzy>
        </Adnotacje>
        <RodzajFaktury>#{if corrects, do: "KOR", else: "VAT"}</RodzajFaktury>
        #{correction}
        #{opts[:rows]}
        <Platnosc>
          <TerminPlatnosci><Termin>2026-12-15</Termin></TerminPlatnosci>
          <FormaPlatnosci>6</FormaPlatnosci>
        </Platnosc>
      </Fa>
    </Faktura>
    """
  end
end
