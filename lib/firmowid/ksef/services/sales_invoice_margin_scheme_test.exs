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
  alias Firmowid.Invoicing.Services.SalesInvoiceCopy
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
    exempt = &"<P_9B>#{&1}</P_9B><P_11A>#{&1}</P_11A><P_12>zw</P_12>"
    rated = "<P_9A>100.00</P_9A><P_11>100.00</P_11><P_12>23</P_12>"

    xml =
      invoice_xml("P_PMarzy_2",
        totals: "<P_13_1>100.00</P_13_1><P_14_1>23.00</P_14_1><P_13_11>1000.00</P_13_11>",
        gross: "1123.00",
        rows: row(exempt.("1000.00")) <> row(rated)
      )

    # It changes the sale under the scheme alone and repeats the other one.
    correction =
      invoice_xml("P_PMarzy_2",
        corrects: @original,
        totals: "<P_13_7>0.00</P_13_7><P_13_11>-100.00</P_13_11>",
        gross: "-100.00",
        rows:
          row(exempt.("1000.00"), "<StanPrzed>1</StanPrzed>") <>
            row(rated, "<StanPrzed>1</StanPrzed>") <> row(exempt.("900.00")) <> row(rated)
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

    # The line under the scheme has no net amount, and the net total leaves it out.
    assert html =~ "1000,00 brutto marża — 1000,00"
    assert html =~ "100,00 23% 100,00"

    assert html =~
             "Wartość netto: 100,00 zł Wartość całkowita VAT: 23,00 zł " <>
               "Sprzedaż w procedurze marży: 1000,00 zł Razem do zapłaty: 1123,00 zł"

    html = document(imported(@correction, scope), invoice)
    assert html =~ "Wartość netto: 100,00 zł 100,00 zł 0,00 zł"
    assert html =~ "Sprzedaż w procedurze marży: 1000,00 zł 900,00 zł -100,00 zł"
  end

  for {states, before?} <- [{"the lines before it", true}, {"only the lines after it", false}] do
    test "a correction that states #{states} keeps the rate of an unchanged line without VAT", %{
      scope: scope,
      model: model
    } do
      line = fn amount, rate ->
        "<P_9A>#{amount}</P_9A><P_11>#{amount}</P_11><P_12>#{rate}</P_12>"
      end

      unchanged = [line.("100.00", "23"), line.("50.00", "zw"), line.("30.00", "0 KR")]
      margin = "<P_11A>1000.00</P_11A>"
      lowered = "<P_11A>900.00</P_11A>"
      before = "<StanPrzed>1</StanPrzed>"

      original =
        invoice_xml("P_PMarzy_2",
          totals:
            "<P_13_1>100.00</P_13_1><P_14_1>23.00</P_14_1><P_13_6_1>30.00</P_13_6_1>" <>
              "<P_13_7>50.00</P_13_7><P_13_11>1000.00</P_13_11>",
          gross: "1203.00",
          rows: Enum.map_join([margin | unchanged], &row/1)
        )

      before_rows =
        if unquote(before?), do: Enum.map([margin | unchanged], &row(&1, before)), else: []

      correction =
        invoice_xml("P_PMarzy_2",
          corrects: @original,
          totals: "<P_13_11>-100.00</P_13_11>",
          gross: "-100.00",
          rows: Enum.join(before_rows ++ Enum.map([lowered | unchanged], &row/1))
        )

      for xml <- [original, correction], do: assert(:ok = validate_xml(xml, model))

      assert %{created: 2, skipped: []} =
               import_documents([{@original, original}, {@correction, correction}], scope)

      invoice = imported(@correction, scope)
      assert invoice.amount == Money.new(:PLN, "1103.00")
      assert Enum.map(invoice.sales_invoice_items, & &1.vat_rate) == [nil, "23", "zw", "0 KR"]
    end
  end

  # The other line is told by its value when it has the same name, and by its name when the value is the same.
  for {name, value, before, after_correction} <- [
        {"Przykładowa sprzedaż", "50.00", "1050.00", "950.00"},
        {"Ubezpieczenie", "900.00", "1900.00", "1800.00"}
      ] do
    test "a correction keeps a line under the scheme that names the rate of the line #{name} #{value}",
         %{
           scope: scope,
           model: model
         } do
      margin = fn amount -> "<P_11A>#{amount}</P_11A><P_12>zw</P_12>" end

      original =
        invoice_xml("P_PMarzy_2",
          totals: "<P_13_7>#{unquote(value)}</P_13_7><P_13_11>1000.00</P_13_11>",
          gross: unquote(before),
          rows: gross_row("1000.00") <> exempt_row(unquote(name), unquote(value))
        )

      correction =
        invoice_xml("P_PMarzy_2",
          corrects: @original,
          totals: "<P_13_11>-100.00</P_13_11>",
          gross: "-100.00",
          rows: row(margin.("1000.00"), "<StanPrzed>1</StanPrzed>") <> row(margin.("900.00"))
        )

      for xml <- [original, correction], do: assert(:ok = validate_xml(xml, model))

      assert %{created: 2, skipped: []} =
               import_documents([{@original, original}, {@correction, correction}], scope)

      invoice = imported(@correction, scope)
      assert invoice.amount == Money.new(:PLN, unquote(after_correction))
      assert Enum.map(invoice.sales_invoice_items, & &1.vat_rate) == [nil, "zw"]
    end
  end

  test "a correction that states differences changes the prices of ordinary lines it has no total for",
       %{
         scope: scope,
         model: model
       } do
    original =
      invoice_xml("P_PMarzy_2",
        totals: "<P_13_7>100.00</P_13_7><P_13_11>1000.00</P_13_11>",
        gross: "1100.00",
        rows:
          gross_row("1000.00") <>
            exempt_row("Ubezpieczenie", "50.00") <> exempt_row("Opieka", "50.00")
      )

    differences = exempt_row("Ubezpieczenie", "10.00") <> exempt_row("Opieka", "-10.00")

    correction =
      invoice_xml("P_PMarzy_2",
        corrects: @original,
        totals: "<P_13_11>0.00</P_13_11>",
        gross: "0.00",
        rows: String.replace(differences, "<P_8B>1</P_8B>", "")
      )

    for xml <- [original, correction], do: assert(:ok = validate_xml(xml, model))

    assert %{created: 2, skipped: []} =
             import_documents([{@original, original}, {@correction, correction}], scope)

    items = imported(@correction, scope).sales_invoice_items

    assert Enum.map(items, &{&1.vat_rate, Decimal.to_string(Decimal.round(&1.net_value, 2))}) ==
             [{nil, "1000.00"}, {"zw", "60.00"}, {"zw", "40.00"}]
  end

  # The lines in the margin scheme and the exempt ones have the same names, and so do the changes of both, which
  # state no total for the exempt ones: {name, amount} of each line, without a rate when in the scheme.
  for {label, before, changes, expected} <- [
        {"exempt lines told by their amounts before it",
         [{"Wycieczka", "1000.00"}, {"Wycieczka", "50.00", "zw"}, {"Wycieczka", "30.00", "zw"}],
         [before: {"Wycieczka", "50.00"}, before: {"Wycieczka", "30.00"}] ++
           [after: {"Wycieczka", "40.00"}, after: {"Wycieczka", "40.00"}],
         [{nil, "1000.00"}, {"zw", "40.00"}, {"zw", "40.00"}]},
        {"exempt lines to the amount of a line in the scheme",
         [{"Wycieczka", "40.00"}, {"Wycieczka", "50.00", "zw"}, {"Wycieczka", "30.00", "zw"}],
         [before: {"Wycieczka", "50.00"}, before: {"Wycieczka", "30.00"}] ++
           [after: {"Wycieczka", "40.00"}, after: {"Wycieczka", "40.00"}],
         [{nil, "40.00"}, {"zw", "40.00"}, {"zw", "40.00"}]},
        {"lines it lists in another order after it",
         [{"Wycieczka", "1000.00"}, {"Wycieczka", "50.00", "zw"}, {"Wycieczka", "30.00", "zw"}],
         [
           before: {"Wycieczka", "1000.00"},
           before: {"Wycieczka", "50.00"},
           before: {"Wycieczka", "30.00"}
         ] ++
           [
             after: {"Wycieczka", "40.00"},
             after: {"Wycieczka", "40.00"},
             after: {"Wycieczka", "900.00"}
           ], [{"zw", "40.00"}, {"zw", "40.00"}, {nil, "900.00"}]},
        {"lines told by their place when their amounts are those of other lines",
         [
           {"Wycieczka", "40.00"},
           {"Wycieczka", "50.00", "zw"},
           {"Wycieczka", "30.00", "zw"},
           {"Wycieczka", "10.00"}
         ],
         for(amount <- ~w[40.00 50.00 30.00 10.00], do: {:before, {"Wycieczka", amount}}) ++
           for(amount <- ~w[10.00 40.00 40.00 30.00], do: {:after, {"Wycieczka", amount}}),
         [{nil, "10.00"}, {"zw", "40.00"}, {"zw", "40.00"}, {nil, "30.00"}]},
        {"many lines in the scheme by differences that do not cancel out",
         for(name <- ~w[A B C D E F G H I J K L], do: {name, "100.00"}) ++
           for(name <- ~w[A B C D E F G H I J K L], do: {name, "50.00", "zw"}),
         for(name <- ~w[A B C D E F G H I J K], do: {:after, {name, "1.00"}}) ++
           [after: {"L", "-8.50"}],
         List.duplicate({nil, "101.00"}, 11) ++
           [{nil, "91.50"}] ++ List.duplicate({"zw", "50.00"}, 12)},
        {"none of many equal lines", List.duplicate({"Wycieczka", "50.00"}, 11) ++ [{"Wycieczka", "50.00", "zw"}],
         List.duplicate({:before, {"Wycieczka", "50.00"}}, 11) ++
           List.duplicate({:after, {"Wycieczka", "50.00"}}, 11), List.duplicate({nil, "50.00"}, 11) ++ [{"zw", "50.00"}]},
        {"exempt lines told by their total in the complete state after it",
         [{"Wycieczka", "1000.00"}, {"Wycieczka", "50.00", "zw"}, {"Wycieczka", "30.00", "zw"}],
         [
           after: {"Wycieczka", "900.00"},
           after: {"Wycieczka", "40.00"},
           after: {"Wycieczka", "40.00"}
         ], [{nil, "900.00"}, {"zw", "40.00"}, {"zw", "40.00"}]},
        {"one of two lines of the same name and amount, both listed",
         [{"Wycieczka", "50.00"}, {"Wycieczka", "50.00", "zw"}],
         [before: {"Wycieczka", "50.00"}, before: {"Wycieczka", "50.00"}] ++
           [after: {"Wycieczka", "50.00"}, after: {"Wycieczka", "40.00"}], [{nil, "40.00"}, {"zw", "50.00"}]},
        {"lines in the scheme by differences that do not cancel out",
         [{"Wycieczka", "1000.00"}, {"Opieka", "500.00"}] ++
           [{"Wycieczka", "50.00", "zw"}, {"Opieka", "50.00", "zw"}],
         [after: {"Wycieczka", "-100.00"}, after: {"Opieka", "30.00"}],
         [{nil, "900.00"}, {nil, "530.00"}, {"zw", "50.00"}, {"zw", "50.00"}]}
      ] do
    test "a correction changes #{label}", %{scope: scope, model: model} do
      assert %{created: 2, skipped: []} =
               import_mixed(unquote(Macro.escape(before)), unquote(changes), scope, model)

      items = imported(@correction, scope).sales_invoice_items

      assert Enum.map(items, &{&1.vat_rate, Decimal.to_string(Decimal.round(&1.net_value, 2))}) ==
               unquote(expected)
    end
  end

  for {label, changes} <- [
        {"differences", [after: {"Wycieczka", "10.00"}, after: {"Opieka", "-10.00"}]},
        {"lines before it",
         [before: {"Wycieczka", "50.00"}, before: {"Opieka", "50.00"}] ++
           [after: {"Wycieczka", "60.00"}, after: {"Opieka", "40.00"}]}
      ] do
    test "skips a correction whose #{label} may change the lines in the scheme or the exempt ones",
         %{scope: scope, model: model} do
      before =
        for rate <- [[], ["zw"]],
            name <- ["Wycieczka", "Opieka"],
            do: List.to_tuple([name, "50.00" | rate])

      assert %{created: 1, skipped: [%{ksef_number: @correction, reason: reason}]} =
               import_mixed(before, unquote(changes), scope, model)

      assert reason =~ ~r/same name|tej samej nazwie/
    end
  end

  # The new line names the rate of a line of another name, in the second case with the same value too.
  for {element, before, after_correction} <- [
        {"P_PMarzyN", "", "100.00"},
        {"P_PMarzy_2", "1000.00", "1100.00"}
      ] do
    test "a correction adds a line under the scheme that names a rate to an invoice with #{element}",
         %{
           scope: scope,
           model: model
         } do
      margin = unquote(before)

      totals =
        "<P_13_7>50.00</P_13_7>" <> if(margin == "", do: "", else: "<P_13_11>#{margin}</P_13_11>")

      rows =
        if(margin == "", do: "", else: gross_row(margin)) <> exempt_row("Ubezpieczenie", "50.00")

      gross = if margin == "", do: "50.00", else: "1050.00"
      opts = [totals: totals, gross: gross, rows: rows]

      original =
        if unquote(element) == "P_PMarzyN",
          do: ordinary_xml(opts),
          else: invoice_xml(unquote(element), opts)

      correction =
        invoice_xml("P_PMarzy_2",
          corrects: @original,
          totals: "<P_13_11>50.00</P_13_11>",
          gross: "50.00",
          rows: exempt_row("Dodatkowa usługa", "50.00")
        )

      for xml <- [original, correction], do: assert(:ok = validate_xml(xml, model))

      assert %{created: 2, skipped: []} =
               import_documents([{@original, original}, {@correction, correction}], scope)

      invoice = imported(@correction, scope)
      assert invoice.amount == Money.new(:PLN, unquote(after_correction))
      assert List.last(invoice.sales_invoice_items).vat_rate == nil
    end
  end

  test "imports a correction that ends the scheme of an invoice issued outside KSeF", %{
    scope: scope,
    model: model
  } do
    xml =
      ordinary_xml(
        corrects: :outside_ksef,
        totals: "<P_13_1>1000.00</P_13_1><P_14_1>230.00</P_14_1><P_13_11>-1230.00</P_13_11>",
        gross: "0.00",
        rows:
          gross_row("1230.00", before?: true) <>
            row("<P_9A>1000.00</P_9A><P_11>1000.00</P_11><P_12>23</P_12>")
      )

    assert :ok = validate_xml(xml, model)
    assert %{created: 1, skipped: []} = import_documents([{@correction, xml}], scope)

    invoice = imported(@correction, scope)
    assert invoice.amount == Money.new(:PLN, "0.00")
    assert Decimal.equal?(invoice.vat_value, "230.00")

    assert %{nil => margin, "23" => net} =
             Map.new(invoice.sales_invoice_items, &{&1.vat_rate, Decimal.to_string(&1.net_value)})

    assert {margin, net} == {"-1230.00", "1000.00"}
    assert document(invoice) =~ "Wartość netto: 1000,00 zł"

    # A copy would charge VAT on the gross price of the line in the scheme, which the document no longer marks.
    assert {:error, error} = SalesInvoiceCopy.source(invoice.id, scope)
    assert Exception.message(error) =~ "margin scheme"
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
             SalesInvoiceCopy.source(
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

  # An invoice with these lines and its correction, which names the exempt rate on every line it lists. The
  # change of the exempt lines' total is zero, so the document leaves it out.
  defp import_mixed(before, changes, scope, model) do
    total = fn lines -> Enum.reduce(lines, Decimal.new(0), &Decimal.add(elem(&1, 1), &2)) end
    {exempt, margin} = Enum.split_with(before, &(tuple_size(&1) == 3))

    original =
      invoice_xml("P_PMarzy_2",
        totals: "<P_13_7>#{total.(exempt)}</P_13_7><P_13_11>#{total.(margin)}</P_13_11>",
        gross: total.(before),
        rows:
          Enum.map_join(before, fn
            {name, amount} ->
              amount |> gross_row() |> String.replace("Przykładowa sprzedaż", name)

            {name, amount, "zw"} ->
              exempt_row(name, amount)
          end)
      )

    listed = for {:after, line} <- changes, do: line
    replaced = for {:before, line} <- changes, do: line

    complete? = replaced == [] and length(listed) == length(before)

    change =
      Decimal.sub(total.(listed), if(complete?, do: total.(before), else: total.(replaced)))

    correction =
      invoice_xml("P_PMarzy_2",
        corrects: @original,
        totals: "<P_13_11>#{change}</P_13_11>",
        gross: change,
        rows:
          Enum.map_join(changes, fn
            {:before, {name, amount}} ->
              String.replace(
                exempt_row(name, amount),
                "</FaWiersz>",
                "<StanPrzed>1</StanPrzed></FaWiersz>"
              )

            {:after, {name, amount}} ->
              exempt_row(name, amount)
          end)
      )

    # A difference in price alone states no quantity.
    correction =
      if replaced == [] and not complete?,
        do: String.replace(correction, "<P_8B>1</P_8B>", ""),
        else: correction

    for xml <- [original, correction], do: assert(:ok = validate_xml(xml, model))

    import_documents([{@original, original}, {@correction, correction}], scope)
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

  defp exempt_row(name, value) do
    "<P_11>#{value}</P_11><P_12>zw</P_12>"
    |> row()
    |> String.replace("Przykładowa sprzedaż", name)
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
