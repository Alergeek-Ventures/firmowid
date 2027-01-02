# credo:disable-for-this-file ExDNA.Credo
# This is a broad XSD conformance matrix with many near-identical scenario cases; collapsing
# it would reduce clarity/coverage and requires larger test architecture changes.
defmodule Firmowid.Ksef.Services.InvoiceRendererTest do
  @moduledoc """
  Tests for InvoiceRenderer.render_fa3/1 with XSD validation.

  These tests validate that rendered XML conforms to the official
  KSeF FA(3) XSD schema (schemat.xsd).
  """

  use Firmowid.DataCase, async: false

  import Firmowid.Ksef.KsefTestHelpers

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.SalesInvoiceSettlementEntry
  alias Firmowid.Ksef.Services.InvoiceRenderer
  alias Firmowid.Ksef.Services.SalesInvoiceParser

  # authorize?: false bypasses policies, actor: %{} satisfies require_actor? true
  # on domains like Invoicing.
  @bridge_opts [authorize?: false, actor: %{}]

  @moduletag :ksef_xsd

  setup_all do
    model = compile_ksef_schema!()
    %{model: model}
  end

  setup do
    user = Firmowid.AccountsFixtures.user_fixture()
    %{org_id: user.member.organization_id}
  end

  # ---------------------------------------------------------------------------
  # Domestic VAT Invoices
  # ---------------------------------------------------------------------------

  describe "render_fa3/1 - domestic VAT invoices" do
    test "23% VAT invoice passes XSD validation", %{model: model, org_id: org_id} do
      invoice = build_domestic_invoice(vat_rate: "23", org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert :ok = validate_xml(xml, model)
    end

    test "renders the seller bank account SWIFT, bank name and description after its number", %{
      model: model,
      org_id: org_id
    } do
      invoice = %{
        build_domestic_invoice(org_id: org_id)
        | seller_account_swift: "WBKPPLPP",
          seller_account_bank_name: "Bank Przykładowy",
          seller_account_description: "Rachunek VAT & zwrotów"
      }

      xml = invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

      assert xml =~
               ~r{<NrRB>12345678901234567890123456</NrRB>\s*<SWIFT>WBKPPLPP</SWIFT>\s*<NazwaBanku>Bank Przykładowy</NazwaBanku>\s*<OpisRachunku>Rachunek VAT &amp; zwrotów</OpisRachunku>}

      assert :ok = validate_xml(xml, model)
    end

    test "round-trips split payment and another payment method", %{model: model, org_id: org_id} do
      invoice = %{
        build_domestic_invoice(buyer_name: "Acme Sp. z o.o.", org_id: org_id)
        | split_payment: true,
          payment_method: nil,
          payment_description: "Przekaz pocztowy & gotówka"
      }

      xml = invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

      assert xml =~ "<P_18A>1</P_18A>"
      assert xml =~ "<PlatnoscInna>1</PlatnoscInna>"
      assert xml =~ "<OpisPlatnosci>Przekaz pocztowy &amp; gotówka</OpisPlatnosci>"
      refute xml =~ "<FormaPlatnosci>"
      assert :ok = validate_xml(xml, model)

      assert {:ok, attrs} = SalesInvoiceParser.parse(xml)

      assert Map.take(attrs, [:split_payment, :payment_method, :payment_description]) == %{
               split_payment: true,
               payment_method: nil,
               payment_description: "Przekaz pocztowy & gotówka"
             }
    end

    test "8% VAT invoice passes XSD validation", %{model: model, org_id: org_id} do
      invoice = build_domestic_invoice(vat_rate: "8", org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert :ok = validate_xml(xml, model)
    end

    test "5% VAT invoice passes XSD validation", %{model: model, org_id: org_id} do
      invoice = build_domestic_invoice(vat_rate: "5", org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert :ok = validate_xml(xml, model)
    end

    test "multi-rate invoice (23%, 8%, 5%) passes XSD validation", %{model: model, org_id: org_id} do
      invoice = build_multi_rate_invoice(org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert :ok = validate_xml(xml, model)
    end

    test "totals follow the FA(3) field order whatever the order of the lines", %{
      model: model,
      org_id: org_id
    } do
      invoice = build_domestic_invoice(vat_rate: "zw", org_id: org_id)

      for {rate, index} <- [{"0 KR", 1}, {"23", 2}] do
        Ash.Seed.seed!(SalesInvoiceItem, %{
          sales_invoice_id: invoice.id,
          organization_id: org_id,
          index: index,
          name: "Usluga #{rate}",
          quantity: Decimal.new("1"),
          unit: "szt.",
          unit_price: Decimal.new("100.00"),
          vat_rate: rate
        })
      end

      xml = invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

      assert xml =~ ~r/<P_14_1>.*<P_13_6_1>.*<P_13_7>/s
      assert :ok = validate_xml(xml, model)
    end

    test "0% domestic rate (0 KR) passes XSD validation", %{model: model, org_id: org_id} do
      invoice = build_domestic_invoice(vat_rate: "0 KR", org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert :ok = validate_xml(xml, model)
    end

    test "company buyer name prefers the full legal name over display name", %{
      model: model,
      org_id: org_id
    } do
      invoice = build_domestic_invoice(org_id: org_id)

      invoice =
        Ash.Seed.update!(invoice, %{
          buyer_full_name: "Buyer Full Legal Name Sp. z o.o.",
          buyer_display_name: "Buyer Short Label"
        })

      xml = InvoiceRenderer.render_fa3(invoice)
      [buyer_section] = Regex.run(~r/<Podmiot2>.*?<\/Podmiot2>/s, xml, capture: :first)

      assert buyer_section =~ "<Nazwa>Buyer Full Legal Name Sp. z o.o.</Nazwa>"
      refute buyer_section =~ "<Nazwa>Buyer Short Label</Nazwa>"
      assert :ok = validate_xml(xml, model)
    end
  end

  test "a sub-grosz discount keeps its precision and reconciles the line", %{
    model: model,
    org_id: org_id
  } do
    invoice = build_domestic_invoice(org_id: org_id)

    Ash.Seed.update!(hd(invoice.sales_invoice_items), %{
      unit_price: Decimal.new("100.005"),
      discount: Decimal.new("0.004")
    })

    xml = invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

    assert xml =~
             ~r|<P_9A>100\.005</P_9A>\s*<P_10>0\.004</P_10>\s*<P_11>100\.00</P_11>|

    assert :ok = validate_xml(xml, model)
  end

  test "line discounts and sub-grosz prices are rendered in FA(3) order", %{
    model: model,
    org_id: org_id
  } do
    invoice = build_domestic_invoice(org_id: org_id, items: 2)
    [discounted, precise] = invoice.sales_invoice_items

    Ash.Seed.update!(discounted, %{discount: Decimal.new("10.00")})
    Ash.Seed.update!(precise, %{unit_price: Decimal.new("0.33330000")})

    invoice =
      Ash.load!(
        invoice,
        [sales_invoice_items: [:net_value, :vat_value, :gross_value]],
        Keyword.put(@bridge_opts, :tenant, org_id)
      )

    xml = invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

    assert xml =~ ~r|<P_9A>100\.00</P_9A>\s*<P_10>10\.00</P_10>\s*<P_11>90\.00</P_11>|
    assert xml =~ ~r|<P_9A>0\.3333</P_9A>\s*<P_11>0\.33</P_11>|
    assert xml =~ ~r|<P_13_1>90\.33</P_13_1>\s*<P_14_1>20\.78</P_14_1>|
    assert :ok = validate_xml(xml, model)
  end

  test "a net price the creator derived from a gross price is stated to the grosz", %{
    model: model,
    org_id: org_id
  } do
    invoice = build_domestic_invoice(org_id: org_id)

    Ash.Seed.update!(hd(invoice.sales_invoice_items), %{
      unit_price: Decimal.div(Decimal.new("100.00"), Decimal.new("1.08")),
      vat_rate: "8"
    })

    xml = invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

    assert xml =~ ~r|<P_9A>92\.59</P_9A>\s*<P_11>92\.59</P_11>|
    assert :ok = validate_xml(xml, model)
  end

  test "states charges and deductions in Rozliczenie before the payment", %{
    model: model,
    org_id: org_id
  } do
    invoice = build_domestic_invoice(org_id: org_id)

    seed_entry = fn index, kind, amount, reason ->
      Ash.Seed.seed!(SalesInvoiceSettlementEntry, %{
        sales_invoice_id: invoice.id,
        organization_id: org_id,
        index: index,
        kind: kind,
        amount: Decimal.new(amount),
        reason: reason
      })
    end

    seed_entry.(0, :charge, "50.00", "Kaucja")
    seed_entry.(1, :deduction, "20.50", "Zaliczka & rabat")

    xml = invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

    assert xml =~
             ~r{</FaWiersz>\s*<Rozliczenie>\s*<Obciazenia>\s*<Kwota>50\.00</Kwota>\s*<Powod>Kaucja</Powod>\s*</Obciazenia>\s*<SumaObciazen>50\.00</SumaObciazen>\s*<Odliczenia>\s*<Kwota>20\.50</Kwota>\s*<Powod>Zaliczka &amp; rabat</Powod>\s*</Odliczenia>\s*<SumaOdliczen>20\.50</SumaOdliczen>\s*<DoZaplaty>152\.50</DoZaplaty>\s*</Rozliczenie>\s*<Platnosc>}

    assert :ok = validate_xml(xml, model)

    # Deductions above the total leave an overpayment to settle.
    seed_entry.(2, :deduction, "300.00", "Zaliczka")

    xml = invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

    assert xml =~
             ~r{<SumaOdliczen>320\.50</SumaOdliczen>\s*<DoRozliczenia>147\.50</DoRozliczenia>}

    assert :ok = validate_xml(xml, model)
  end

  # ---------------------------------------------------------------------------
  # Reverse Charge Invoices
  # ---------------------------------------------------------------------------

  describe "render_fa3/1 - reverse charge invoices" do
    test "EU B2B reverse charge invoice passes XSD validation", %{model: model, org_id: org_id} do
      invoice = build_reverse_charge_invoice(org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert :ok = validate_xml(xml, model)
    end

    test "reverse charge with EUR currency passes XSD validation", %{model: model, org_id: org_id} do
      invoice = build_reverse_charge_invoice(currency: "EUR", org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert :ok = validate_xml(xml, model)
    end

    test "reverse charge with USD currency passes XSD validation", %{model: model, org_id: org_id} do
      invoice = build_reverse_charge_invoice(currency: "USD", org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert :ok = validate_xml(xml, model)
    end

    test "reverse charge with PLN currency passes XSD validation", %{model: model, org_id: org_id} do
      invoice = build_reverse_charge_invoice(currency: "PLN", org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert :ok = validate_xml(xml, model)
    end
  end

  # ---------------------------------------------------------------------------
  # Buyer Identification Types
  # ---------------------------------------------------------------------------

  describe "render_fa3/1 - buyer identification types" do
    test "Polish NIP buyer passes XSD validation", %{model: model, org_id: org_id} do
      invoice = build_domestic_invoice(buyer_id: :nip, org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert :ok = validate_xml(xml, model)
    end

    test "EU VAT buyer (KodUE + NrVatUE) passes XSD validation", %{model: model, org_id: org_id} do
      invoice = build_eu_vat_invoice(org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert :ok = validate_xml(xml, model)
    end

    test "renders the seller VAT prefix of an imported invoice before its NIP", %{
      model: model,
      org_id: org_id
    } do
      invoice = %{build_eu_vat_invoice(org_id: org_id) | seller_vat_prefix: "PL"}
      xml = invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

      assert xml =~
               ~r{<Podmiot1>\s*<PrefiksPodatnika>PL</PrefiksPodatnika>\s*<DaneIdentyfikacyjne>}

      assert :ok = validate_xml(xml, model)
    end

    test "other ID buyer (non-EU with NrID) passes XSD validation", %{
      model: model,
      org_id: org_id
    } do
      invoice = build_other_id_invoice(org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert :ok = validate_xml(xml, model)
    end

    test "no ID buyer (BrakID=1) passes XSD validation", %{model: model, org_id: org_id} do
      invoice = build_no_id_invoice(org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert :ok = validate_xml(xml, model)
    end
  end

  # ---------------------------------------------------------------------------
  # Correction Invoices (KOR)
  # ---------------------------------------------------------------------------

  describe "render_fa3/1 - foreign currency VAT in PLN" do
    # `in_currency/2` converts at 4.00.
    test "converts a foreign-currency invoice's VAT and a correction's change to PLN", %{
      model: model,
      org_id: org_id
    } do
      original =
        [org_id: org_id]
        |> build_domestic_invoice()
        |> in_currency("EUR")
        |> simulate_ksef_submission(with_ksef_number: true)

      xml = original |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()
      assert xml =~ "<P_14_1W>92.00</P_14_1W>"
      assert :ok = validate_xml(xml, model)

      correction = build_correction_invoice(original)
      xml = correction |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()
      assert xml =~ "<P_14_1W>-184.00</P_14_1W>"
      assert :ok = validate_xml(xml, model)
    end

    test "states a correction's change between the rounded group VAT of both states", %{
      model: model,
      org_id: org_id
    } do
      # 0.02 → 0.03 EUR net at 23%: the documents show VAT 0.00 and 0.01 EUR, 0.00 and 0.04 PLN.
      original =
        [org_id: org_id, quantity: Decimal.new("0.0002")]
        |> build_domestic_invoice()
        |> in_currency("EUR")
        |> simulate_ksef_submission(with_ksef_number: true)

      correction =
        build_correction_invoice(original,
          items: [
            %{
              name: "Usluga programistyczna",
              quantity: Decimal.new("0.0003"),
              unit: "szt.",
              unit_price: Decimal.new("100.00"),
              vat_rate: "23"
            }
          ]
        )

      xml = correction |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()
      assert xml =~ "<P_14_1>0.01</P_14_1>"
      assert xml =~ "<P_14_1W>0.04</P_14_1W>"
      assert :ok = validate_xml(xml, model)
    end

    test "states an imported invoice's own PLN VAT as its cancellation's before side", %{
      model: model
    } do
      admin = Firmowid.AccountsFixtures.admin_fixture()
      Firmowid.InvoicingFixtures.connect_ksef!(admin.member.organization_id)
      scope = %Firmowid.Scope{actor: admin, tenant: admin.member.organization_id}

      # Its lines convert to 92.00 at 4.00; the document states 92.02, which its cancellation repeats.
      original =
        [org_id: admin.member.organization_id]
        |> build_domestic_invoice()
        |> in_currency("EUR")
        |> simulate_ksef_submission(with_ksef_number: true)
        |> Ash.Seed.update!(%{stated_vat_pln: %{:P_14_1 => Decimal.new("92.02")}})

      cancellation =
        :manual
        |> Oban.Testing.with_testing_mode(fn ->
          SalesInvoice.cancel!(original.id, scope: scope)
        end)
        |> Ash.load!(
          [:sales_invoice_items, corrected_invoice: :sales_invoice_items],
          Keyword.put(@bridge_opts, :tenant, original.organization_id)
        )

      xml = cancellation |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

      assert xml =~ "<P_14_1W>-92.02</P_14_1W>"
      assert :ok = validate_xml(xml, model)
    end
  end

  describe "render_fa3/1 - correction invoices" do
    test "KOR invoice with KSeF number passes XSD validation", %{model: model, org_id: org_id} do
      original =
        simulate_ksef_submission(build_domestic_invoice(org_id: org_id), with_ksef_number: true)

      correction = build_correction_invoice(original)
      xml = InvoiceRenderer.render_fa3(correction)

      assert :ok = validate_xml(xml, model)
    end

    test "KOR moving lines from 22% to 23% sums both rates in one P_13_1", %{
      model: model,
      org_id: org_id
    } do
      original =
        simulate_ksef_submission(build_domestic_invoice(org_id: org_id, vat_rate: "22"),
          with_ksef_number: true
        )

      correction =
        build_correction_invoice(original,
          items: [
            %{
              name: "Usluga programistyczna",
              quantity: Decimal.new("1"),
              unit: "szt.",
              unit_price: Decimal.new("100.00"),
              vat_rate: "23"
            }
          ]
        )

      xml = correction |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()
      assert xml =~ "<P_13_1>0.00</P_13_1>"
      assert xml =~ "<P_14_1>1.00</P_14_1>"
      assert :ok = validate_xml(xml, model)
    end

    test "states the period the correction changes VAT in, and omits it when unstated", %{
      model: model,
      org_id: org_id
    } do
      original =
        simulate_ksef_submission(build_domestic_invoice(org_id: org_id), with_ksef_number: true)

      correction =
        original
        |> build_correction_invoice()
        |> Ash.Seed.update!(%{
          correction_reason: "Obniżka ceny po negocjacjach",
          correction_effect: :issue_date
        })

      xml = correction |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

      assert xml =~
               ~r{<PrzyczynaKorekty>Obniżka ceny po negocjacjach</PrzyczynaKorekty>\s*<TypKorekty>2</TypKorekty>\s*<DaneFaKorygowanej>}

      assert :ok = validate_xml(xml, model)

      xml =
        correction
        |> Ash.Seed.update!(%{correction_effect: nil})
        |> InvoiceRenderer.render_fa3()
        |> IO.iodata_to_binary()

      refute xml =~ "<TypKorekty>"
      assert :ok = validate_xml(xml, model)
    end

    test "KOR for reverse charge invoice passes XSD validation", %{model: model, org_id: org_id} do
      original =
        simulate_ksef_submission(build_reverse_charge_invoice(org_id: org_id),
          with_ksef_number: true
        )

      correction = build_correction_invoice(original)
      xml = InvoiceRenderer.render_fa3(correction)

      assert :ok = validate_xml(xml, model)
    end

    test "cancellation correction (zeroed items) passes XSD validation", %{model: model} do
      # Cancelling issues a correction to KSeF, which needs an accountant and a KSeF connection.
      admin = Firmowid.AccountsFixtures.admin_fixture()
      Firmowid.InvoicingFixtures.connect_ksef!(admin.member.organization_id)

      original =
        simulate_ksef_submission(build_domestic_invoice(org_id: admin.member.organization_id),
          with_ksef_number: true
        )

      [item] = original.sales_invoice_items
      Ash.Seed.update!(item, %{discount: Decimal.new("10.00")})

      opts = Keyword.put(@bridge_opts, :tenant, original.organization_id)

      cancellation =
        :manual
        |> Oban.Testing.with_testing_mode(fn ->
          SalesInvoice.cancel!(original.id,
            scope: %Firmowid.Scope{actor: admin, tenant: admin.member.organization_id}
          )
        end)
        |> Ash.load!([:sales_invoice_items, corrected_invoice: :sales_invoice_items], opts)

      xml = InvoiceRenderer.render_fa3(cancellation)

      assert :ok = validate_xml(xml, model)

      # should include before+after rows for changed items
      assert length(Regex.scan(~r/<FaWiersz>/, xml)) >= 2

      assert xml =~
               ~r|<P_10>10\.00</P_10>\s*<P_11>90\.00</P_11>\s*<P_12>23</P_12>\s*<StanPrzed>1</StanPrzed>|

      assert xml =~ ~r|<P_8B>0</P_8B>\s*<P_9A>100\.00</P_9A>\s*<P_11>0\.00</P_11>|
      assert xml =~ "<P_15>-110.70</P_15>"
    end
  end

  describe "render_fa3/1 - corrections of an imported document without some details" do
    # FA(3) lets other software leave out the buyer's tax ID (BrakID) and address, the payment method
    # and the account for a transfer; the correction keeps them as the corrected document states them.
    test "cancels invoices without a buyer tax ID or address, a payment method or an account", %{
      model: model
    } do
      admin = Firmowid.AccountsFixtures.admin_fixture()
      Firmowid.InvoicingFixtures.connect_ksef!(admin.member.organization_id)
      scope = %Firmowid.Scope{actor: admin, tenant: admin.member.organization_id}

      for missing <- [
            %{buyer_id: nil, payment_method: nil},
            %{buyer_id: nil, seller_account_number: nil},
            %{buyer_id: nil, buyer_address: nil}
          ] do
        original =
          [org_id: admin.member.organization_id]
          |> build_eu_vat_invoice()
          |> Ash.Seed.update!(missing)
          |> simulate_ksef_submission(with_ksef_number: true)

        cancellation =
          :manual
          |> Oban.Testing.with_testing_mode(fn ->
            SalesInvoice.cancel!(original.id, scope: scope)
          end)
          |> Ash.load!(
            [:sales_invoice_items, corrected_invoice: :sales_invoice_items],
            Keyword.put(@bridge_opts, :tenant, original.organization_id)
          )

        xml = cancellation |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

        assert xml =~ "<BrakID>1</BrakID>"
        refute xml =~ "<NrVatUE>"
        assert xml =~ "<FormaPlatnosci>" == not is_nil(original.payment_method)
        assert xml =~ "<RachunekBankowy>" == not is_nil(original.seller_account_number)
        assert xml =~ ~r"<Podmiot2>.*<Adres>.*</Podmiot2>"s == not is_nil(original.buyer_address)
        assert :ok = validate_xml(xml, model)
      end

      # A consumer named by one word, and a buyer whose tax ID states no country.
      # The latter is not a domestic buyer, whose reverse charge has the rate "oo".
      for {buyer, change, expected} <- [
            {%{buyer_type: :individual, buyer_country: "PL", buyer_surname: "Konsument"}, %{}, ["<BrakID>1</BrakID>"]},
            {%{buyer_id: "987654321", buyer_country: nil, buyer_other_tax_id: true}, %{is_reverse_charge: true},
             ["<NrID>987654321</NrID>", "<P_12>np I</P_12>"]}
          ] do
        original =
          [org_id: admin.member.organization_id]
          |> build_eu_vat_invoice()
          |> Ash.Seed.update!(Map.merge(%{buyer_id: nil, buyer_address: nil}, buyer))
          |> simulate_ksef_submission(with_ksef_number: true)

        correct = fn change ->
          Oban.Testing.with_testing_mode(:manual, fn ->
            Firmowid.Invoicing.correct_sales_invoice(
              Map.merge(
                %{
                  original_invoice_id: original.id,
                  invoice_number: "FK/#{System.unique_integer([:positive])}/2026",
                  buyer_email: "biuro@example.com",
                  sales_invoice_items:
                    Enum.map(
                      original.sales_invoice_items,
                      &Map.take(&1, [:index, :name, :quantity, :unit, :unit_price, :vat_rate])
                    )
                },
                change
              ),
              scope: scope
            )
          end)
        end

        # The country of an address the invoice does not state changes nothing.
        assert {:error, %{errors: errors}} = correct.(%{buyer_address_country: "FR"})

        assert Enum.any?(errors, &(&1.field == :buyer_address))

        assert {:ok, correction} = correct.(change)
        xml = correction |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

        for element <- expected, do: assert(xml =~ element)
        refute xml =~ "<Podmiot2K>"
        assert :ok = validate_xml(xml, model)
      end

      # An account may be left out, but a stated one still has FA(3)'s 10 to 34 characters.
      # An address may be missing, but a correction cannot remove the one its invoice states.
      original =
        [org_id: admin.member.organization_id]
        |> build_eu_vat_invoice()
        |> simulate_ksef_submission(with_ksef_number: true)

      for {field, change} <- [
            seller_account_number: %{payment_method: :transfer, seller_account_number: "1"},
            seller_account_number: %{payment_method: :transfer, seller_account_number: "-"},
            seller_account_number: %{payment_method: :cash, seller_account_number: "1"},
            buyer_address: %{buyer_address: ""}
          ] do
        assert {:error, %Ash.Error.Invalid{errors: errors}} =
                 Firmowid.Invoicing.correct_sales_invoice(
                   Map.merge(
                     %{original_invoice_id: original.id, invoice_number: "FK/1/2026"},
                     change
                   ),
                   scope: scope
                 )

        assert Enum.any?(errors, &(&1.field == field))
      end
    end
  end

  # The import keeps the document's name as the display name too, which the edit form sends back
  # with the surname the user changed. KSeF must get the name the preview shows.
  test "a corrected consumer's surname replaces the display name that repeated the old one", %{
    model: model
  } do
    admin = Firmowid.AccountsFixtures.admin_fixture()
    Firmowid.InvoicingFixtures.connect_ksef!(admin.member.organization_id)
    scope = %Firmowid.Scope{actor: admin, tenant: admin.member.organization_id}

    for {display_name, kept, name_in_ksef} <- [
          {"Jan  Kowalski", nil, "Jan Nowak"},
          {"Jan z Gdyni", "Jan z Gdyni", "Jan z Gdyni"}
        ] do
      original =
        [org_id: admin.member.organization_id]
        |> build_domestic_invoice()
        |> Ash.Seed.update!(%{
          buyer_type: :individual,
          buyer_id: nil,
          buyer_full_name: nil,
          buyer_given_name: "Jan",
          buyer_surname: "Kowalski",
          buyer_display_name: display_name
        })
        |> simulate_ksef_submission(with_ksef_number: true)

      correction =
        Oban.Testing.with_testing_mode(:manual, fn ->
          Firmowid.Invoicing.correct_sales_invoice!(
            %{
              original_invoice_id: original.id,
              invoice_number: "FK/#{System.unique_integer([:positive])}/2026",
              buyer_given_name: "Jan",
              buyer_surname: "Nowak",
              buyer_display_name: display_name,
              sales_invoice_items:
                Enum.map(
                  original.sales_invoice_items,
                  &Map.take(&1, [:index, :name, :quantity, :unit, :unit_price, :vat_rate])
                )
            },
            scope: scope
          )
        end)

      assert correction.buyer_display_name == kept

      xml = correction |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

      assert xml =~ ~r"<Podmiot2>.*<Nazwa>#{name_in_ksef}</Nazwa>.*</Podmiot2>"s
      assert xml =~ ~r"<Podmiot2K>.*<Nazwa>#{display_name}</Nazwa>.*</Podmiot2K>"s
      assert :ok = validate_xml(xml, model)
    end
  end

  test "render_fa3/1 sends a spaced account number without its spaces" do
    # Written in groups, a Polish IBAN has 35 characters, over FA(3)'s limit of 34.
    admin = Firmowid.AccountsFixtures.admin_fixture()

    xml =
      [org_id: admin.member.organization_id]
      |> build_eu_vat_invoice()
      |> Ash.Seed.update!(%{seller_account_number: "PL61 1090 1014 0000 0712 1981 2874"})
      |> InvoiceRenderer.render_fa3()
      |> IO.iodata_to_binary()

    assert xml =~ "<NrRB>PL61109010140000071219812874</NrRB>"
  end

  describe "render_fa3/1 - buyer correspondence address" do
    test "states a correspondence address that differs from the buyer's address", %{
      model: model,
      org_id: org_id
    } do
      invoice =
        [org_id: org_id]
        |> build_domestic_invoice()
        |> Ash.Seed.update!(%{
          buyer_is_different_mail_address: true,
          buyer_mail_address: "skr. poczt. 7, 00-950 Warszawa",
          buyer_mail_country: "PL"
        })

      xml = invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

      assert xml =~
               ~r|</Adres>\s*<AdresKoresp>\s*<KodKraju>PL</KodKraju>\s*<AdresL1>skr. poczt. 7, 00-950 Warszawa</AdresL1>|

      assert :ok = validate_xml(xml, model)
    end
  end

  describe "render_fa3/1 - buyer address country" do
    test "states an address abroad under a Polish tax ID", %{model: model, org_id: org_id} do
      invoice =
        [org_id: org_id]
        |> build_domestic_invoice()
        |> Ash.Seed.update!(%{
          buyer_address: "Teststrasse 1, 10115 Berlin",
          buyer_address_country: "DE"
        })

      xml = invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

      assert xml =~
               ~r{<NIP>9876543210</NIP>.*<Adres>\s*<KodKraju>DE</KodKraju>\s*<AdresL1>Teststrasse 1, 10115 Berlin</AdresL1>}s

      assert :ok = validate_xml(xml, model)
    end
  end

  # ---------------------------------------------------------------------------
  # Advance Invoices
  # ---------------------------------------------------------------------------

  describe "render_fa3/1 - advance invoices" do
    # `in_currency/2` converts at 4.00.
    test "ZAL in a foreign currency states the rate its VAT was converted at", %{org_id: org_id} do
      invoice =
        [org_id: org_id]
        |> build_domestic_invoice()
        |> in_currency("EUR")
        |> Ash.Seed.update!(%{ksef_invoice_kind: :advance})

      xml = invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

      assert xml =~ ~r|</P_15>\s*<KursWalutyZ>4.0</KursWalutyZ>\s*<Adnotacje>|
    end

    test "ZAL for a payment of the whole order states the order instead of rows", %{
      model: model,
      org_id: org_id
    } do
      invoice =
        [org_id: org_id, sale_date: ~D[2026-01-01]]
        |> build_domestic_invoice()
        |> Ash.Seed.update!(%{
          ksef_invoice_kind: :advance,
          payment_method: :card,
          due_date: ~D[2026-01-01]
        })

      xml = IO.iodata_to_binary(InvoiceRenderer.render_fa3(invoice))

      paid =
        ~r/<Platnosc>\s*<Zaplacono>1<\/Zaplacono>\s*<DataZaplaty>2026-01-01<\/DataZaplaty>\s*<FormaPlatnosci>/

      # erlsom names both anonymous sequences of Platnosc SEQ1, so its model lacks the
      # Zaplacono/DataZaplaty branch the schema allows; the rest of the document is validated.
      assert xml =~ paid

      assert :ok =
               xml |> String.replace(paid, "<Platnosc><FormaPlatnosci>") |> validate_xml(model)

      assert xml =~ ~r/<RodzajFaktury>\s*ZAL\s*<\/RodzajFaktury>/
      refute xml =~ "<FaWiersz>"
      refute xml =~ "<TerminPlatnosci>"
      assert [_, p_15] = Regex.run(~r/<P_15>([^<]+)<\/P_15>/, xml)

      assert xml =~
               ~r/<Zamowienie>\s*<WartoscZamowienia>#{p_15}<\/WartoscZamowienia>\s*<ZamowienieWiersz>/
    end

    test "a rate group's net and VAT are the sums of its rounded line nets", %{org_id: org_id} do
      invoice = build_domestic_invoice(org_id: org_id, items: 3)

      Enum.each(invoice.sales_invoice_items, fn item ->
        Ash.Seed.update!(item, %{quantity: 1, unit_price: Decimal.new("0.333")})
      end)

      invoice =
        Ash.load!(
          invoice,
          [sales_invoice_items: [:net_value, :vat_value, :gross_value]],
          Keyword.put(@bridge_opts, :tenant, org_id)
        )

      xml = invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

      assert Regex.scan(~r/<P_11>([^<]+)<\/P_11>/, xml, capture: :all_but_first) ==
               [["0.33"], ["0.33"], ["0.33"]]

      assert xml =~ ~r|<P_13_1>0\.99</P_13_1>\s*<P_14_1>0\.23</P_14_1>|
      assert xml =~ "<P_15>1.22</P_15>"
    end

    test "an issued invoice frozen with its unrounded line amounts keeps its totals", %{
      org_id: org_id
    } do
      invoice = build_domestic_invoice(org_id: org_id, items: 3)

      Enum.each(invoice.sales_invoice_items, fn item ->
        Ash.Seed.update!(item, %{
          quantity: 1,
          unit_price: Decimal.new("0.333"),
          stated_net_value: Decimal.new("0.333"),
          stated_vat_value: Decimal.new("0.07659"),
          stated_gross_value: Decimal.new("0.40959")
        })
      end)

      invoice =
        Ash.load!(
          invoice,
          [:amount, sales_invoice_items: [:net_value, :vat_value, :gross_value]],
          Keyword.put(@bridge_opts, :tenant, org_id)
        )

      xml = invoice |> InvoiceRenderer.render_fa3() |> IO.iodata_to_binary()

      assert xml =~ ~r|<P_13_1>1\.00</P_13_1>\s*<P_14_1>0\.23</P_14_1>|
      assert xml =~ "<P_15>1.23</P_15>"
      assert Decimal.equal?(invoice.amount.amount, Decimal.new("1.23"))
    end
  end

  # ---------------------------------------------------------------------------
  # Edge Cases
  # ---------------------------------------------------------------------------

  describe "render_fa3/1 - edge cases" do
    test "XML special characters in buyer name are properly escaped", %{
      model: model,
      org_id: org_id
    } do
      invoice = build_domestic_invoice(buyer_name: "Test & Co <Corp> \"Ltd\"", org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      # Verify escaping in raw XML
      assert xml =~ "&amp;"
      assert xml =~ "&lt;"
      assert xml =~ "&gt;"
      assert xml =~ "&quot;"

      assert :ok = validate_xml(xml, model)
    end

    test "XML special characters in item name are properly escaped", %{
      model: model,
      org_id: org_id
    } do
      invoice = build_domestic_invoice(item_name: "Service's 'special' <deal>", org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert :ok = validate_xml(xml, model)
    end

    test "large quantities use normal notation (no scientific)", %{model: model, org_id: org_id} do
      invoice = build_domestic_invoice(quantity: Decimal.new("100"), org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      # Verify format in raw XML - should not be scientific notation
      refute xml =~ "1E+2"
      refute xml =~ "1e+2"
      assert xml =~ ">100<"

      assert :ok = validate_xml(xml, model)
    end

    test "very large quantities are formatted correctly", %{model: model, org_id: org_id} do
      invoice = build_domestic_invoice(quantity: Decimal.new("1000000"), org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      # Should not be 1E+6
      refute xml =~ ~r/\d[eE]\+\d/
      assert xml =~ ">1000000<"

      assert :ok = validate_xml(xml, model)
    end

    test "fractional quantities are formatted correctly", %{model: model, org_id: org_id} do
      invoice = build_domestic_invoice(quantity: Decimal.new("0.5"), org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert xml =~ ">0.5<"
      assert :ok = validate_xml(xml, model)
    end

    test "optional sale_date can be omitted", %{model: model, org_id: org_id} do
      invoice = build_domestic_invoice(sale_date: nil, org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      # P_6 element should not be present
      refute xml =~ "<P_6>"

      assert :ok = validate_xml(xml, model)
    end

    test "optional buyer_address can be omitted", %{model: model, org_id: org_id} do
      invoice = build_domestic_invoice(buyer_address: nil, org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      # Buyer Address section should not be present
      # The pattern looks for Adres within Podmiot2
      refute xml =~ ~r/<Podmiot2>.*<Adres>.*<AdresL1>/s

      assert :ok = validate_xml(xml, model)
    end

    test "multiple line items are valid", %{model: model, org_id: org_id} do
      invoice = build_domestic_invoice(items: 5, org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      # Should have 5 FaWiersz elements
      assert length(Regex.scan(~r/<FaWiersz>/, xml)) == 5

      assert :ok = validate_xml(xml, model)
    end

    test "invoice with 10 line items is valid", %{model: model, org_id: org_id} do
      invoice = build_domestic_invoice(items: 10, org_id: org_id)
      xml = InvoiceRenderer.render_fa3(invoice)

      assert length(Regex.scan(~r/<FaWiersz>/, xml)) == 10
      assert :ok = validate_xml(xml, model)
    end
  end

  # ---------------------------------------------------------------------------
  # FA(3) Example Fixtures (Filtered)
  # ---------------------------------------------------------------------------

  describe "render_fa3/1 - FA(3) example fixtures" do
    test "example 2 correction invoice matches fixture (normalized)", %{
      model: model,
      org_id: org_id
    } do
      original = build_example_2_original(org_id)
      original = update_ksef_submission(original, "9999999999-20230908-8BEF280C8D35-4D")

      correction = build_example_2_correction(original)
      xml = InvoiceRenderer.render_fa3(correction)

      assert :ok = validate_xml(xml, model)

      expected = load_example_fixture("FA_3_Przykład_2.xml")

      assert normalize_fa3(xml) == normalize_fa3(expected)
    end

    test "example 5 correction invoice matches fixture (normalized)", %{
      model: model,
      org_id: org_id
    } do
      original = build_example_5_original(org_id)
      original = update_ksef_submission(original, "9999999999-20230908-8BEF280C8D35-4D")

      correction = build_example_5_correction(original)
      xml = InvoiceRenderer.render_fa3(correction)

      assert :ok = validate_xml(xml, model)

      expected = load_example_fixture("FA_3_Przykład_5.xml")

      assert normalize_fa3(xml) == normalize_fa3(expected)
    end
  end

  defp build_example_2_original(org_id) do
    invoice =
      Ash.Seed.seed!(SalesInvoice, %{
        invoice_number: "FV2026/02/150",
        issue_date: ~D[2026-02-15],
        sale_date: ~D[2026-01-27],
        due_date: nil,
        currency: "PLN",
        payment_method: :transfer,
        seller_nip: "9999999999",
        seller_display_name: "ABC AGD sp. z o. o.",
        seller_address: "ul. Kwiatowa 1 m. 2",
        seller_account_number: nil,
        buyer_type: :company,
        buyer_id: "1111111111",
        buyer_full_name: "F.H.U. Jan Kowalski",
        buyer_address: "ul. Polna 1",
        buyer_country: "PL",
        is_reverse_charge: false,
        ksef_invoice_kind: :vat,
        invoice_type: :poland,
        organization_id: org_id
      })

    Ash.Seed.seed!(SalesInvoiceItem, %{
      name: "lodówka Zimnotech mk1",
      quantity: Decimal.new("1"),
      unit: "szt.",
      unit_price: Decimal.new("1626.01"),
      vat_rate: "23",
      sales_invoice_id: invoice.id,
      organization_id: invoice.organization_id,
      index: 0
    })

    Ash.load!(
      invoice,
      [:sales_invoice_items],
      Keyword.put(@bridge_opts, :tenant, invoice.organization_id)
    )
  end

  defp build_example_2_correction(original) do
    correction =
      Ash.Seed.seed!(SalesInvoice, %{
        invoice_number: "FK2026/03/200",
        issue_date: ~D[2026-03-15],
        sale_date: ~D[2026-01-27],
        due_date: nil,
        correction_reason: "obniżka ceny o 200 zł z uwagi na uszkodzenia estetyczne",
        # The example states TypKorekty 3: the correction counts on dates other than its own.
        correction_effect: :other_dates,
        ksef_invoice_kind: :kor,
        corrected_invoice_id: original.id,
        invoice_type: original.invoice_type,
        currency: original.currency,
        payment_method: original.payment_method,
        seller_nip: original.seller_nip,
        seller_display_name: original.seller_display_name,
        seller_address: original.seller_address,
        seller_account_number: original.seller_account_number,
        buyer_type: original.buyer_type,
        buyer_id: original.buyer_id,
        buyer_full_name: original.buyer_full_name,
        buyer_address: original.buyer_address,
        buyer_country: original.buyer_country,
        is_reverse_charge: original.is_reverse_charge,
        organization_id: original.organization_id
      })

    Ash.Seed.seed!(SalesInvoiceItem, %{
      name: "lodówka Zimnotech mk1",
      quantity: Decimal.new("1"),
      unit: "szt.",
      unit_price: Decimal.new("1463.41"),
      vat_rate: "23",
      sales_invoice_id: correction.id,
      organization_id: correction.organization_id,
      index: 0
    })

    Ash.load!(
      correction,
      [:sales_invoice_items, :corrected_invoice],
      Keyword.put(@bridge_opts, :tenant, correction.organization_id)
    )
  end

  defp build_example_5_original(org_id) do
    invoice =
      Ash.Seed.seed!(SalesInvoice, %{
        invoice_number: "FV2026/02/150",
        issue_date: ~D[2026-02-15],
        sale_date: nil,
        due_date: nil,
        currency: "PLN",
        payment_method: :transfer,
        seller_nip: "9999999999",
        seller_display_name: "ABC AGD sp. z o. o.",
        seller_address: "ul. Kwiatowa 1 m. 2",
        seller_account_number: nil,
        buyer_type: :company,
        buyer_id: "1111111111",
        buyer_full_name: "CDE sp. j.",
        buyer_address: "ul. Sadowa 1 lok. 3",
        buyer_country: "PL",
        is_reverse_charge: false,
        ksef_invoice_kind: :vat,
        invoice_type: :poland,
        organization_id: org_id
      })

    Ash.Seed.seed!(SalesInvoiceItem, %{
      name: "Usluga programistyczna",
      quantity: Decimal.new("1"),
      unit: "szt.",
      unit_price: Decimal.new("100.00"),
      vat_rate: "23",
      sales_invoice_id: invoice.id,
      organization_id: invoice.organization_id,
      index: 0
    })

    Ash.load!(
      invoice,
      [:sales_invoice_items],
      Keyword.put(@bridge_opts, :tenant, invoice.organization_id)
    )
  end

  defp update_ksef_submission(invoice, ksef_number) do
    Ash.Seed.update!(invoice, %{locked_at: DateTime.utc_now(), ksef_number: ksef_number})
  end

  defp build_example_5_correction(original) do
    correction =
      Ash.Seed.seed!(SalesInvoice, %{
        invoice_number: "FK2026/04/23",
        issue_date: ~D[2026-04-01],
        sale_date: nil,
        due_date: nil,
        correction_reason: "błędna nazwa nabywcy",
        # The example states TypKorekty 1: the correction counts on the corrected invoice's date.
        correction_effect: :original_date,
        ksef_invoice_kind: :kor,
        corrected_invoice_id: original.id,
        invoice_type: original.invoice_type,
        currency: original.currency,
        payment_method: original.payment_method,
        seller_nip: original.seller_nip,
        seller_display_name: original.seller_display_name,
        seller_address: original.seller_address,
        seller_account_number: original.seller_account_number,
        buyer_type: original.buyer_type,
        buyer_id: original.buyer_id,
        buyer_full_name: "CeDeE s.c.",
        buyer_address: original.buyer_address,
        buyer_country: original.buyer_country,
        is_reverse_charge: original.is_reverse_charge,
        organization_id: original.organization_id
      })

    Ash.Seed.seed!(SalesInvoiceItem, %{
      name: "Usluga programistyczna",
      quantity: Decimal.new("1"),
      unit: "szt.",
      unit_price: Decimal.new("100.00"),
      vat_rate: "23",
      sales_invoice_id: correction.id,
      organization_id: correction.organization_id,
      index: 0
    })

    Ash.load!(
      correction,
      [:sales_invoice_items, :corrected_invoice],
      Keyword.put(@bridge_opts, :tenant, correction.organization_id)
    )
  end

  defp load_example_fixture(name) do
    ["lib", "test", "fixtures", "ksef", "fa3_examples", name]
    |> Path.join()
    |> File.read!()
  end

  defp normalize_fa3(xml) do
    xml
    |> strip_ignored_elements()
    |> strip_prefixed_namespaces()
    |> strip_root_namespace_attrs()
    |> String.replace(["\r", "\n", "\t"], "")
    |> strip_tag_padding()
    |> strip_trailing_zero_decimals()
  end

  defp strip_ignored_elements(xml) do
    ignored_tags = [
      "DataWytworzeniaFa",
      "SystemInfo",
      "DaneKontaktowe",
      "AdresL2",
      "NrKlienta",
      "IDNabywcy",
      "UU_ID",
      "P_1M",
      "Platnosc",
      "Stopka"
    ]

    Enum.reduce(ignored_tags, xml, fn tag, acc ->
      Regex.replace(~r/<#{tag}\b[^>]*>.*?<\/#{tag}>/s, acc, "")
    end)
  end

  defp strip_prefixed_namespaces(xml) do
    Regex.replace(~r/\s+xmlns:[a-zA-Z0-9]+="[^"]+"/, xml, "")
  end

  defp strip_root_namespace_attrs(xml) do
    Regex.replace(~r/<Faktura\b[^>]*>/, xml, "<Faktura>")
  end

  defp strip_tag_padding(xml) do
    xml
    |> then(&Regex.replace(~r/>\s+([^<])/, &1, ">\\1"))
    |> then(&Regex.replace(~r/([^>])\s+</, &1, "\\1<"))
    |> then(&Regex.replace(~r/>\s+</, &1, "><"))
    |> String.trim()
  end

  defp strip_trailing_zero_decimals(xml) do
    Regex.replace(~r/>(-?\d+\.\d+)</, xml, fn _full, number ->
      trimmed =
        number
        |> String.trim_trailing("0")
        |> String.trim_trailing(".")

      ">#{trimmed}<"
    end)
  end
end
