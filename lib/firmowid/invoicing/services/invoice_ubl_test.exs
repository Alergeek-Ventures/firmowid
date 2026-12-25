defmodule Firmowid.Invoicing.Services.InvoiceUblTest do
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.Ksef.KsefTestHelpers, only: [build_reverse_charge_invoice: 1]

  alias Firmowid.Invoicing.Services.InvoiceUbl
  alias Firmowid.Scope

  # The official EN 16931 rules and the UBL 2.1 schema accept these files. Validate them again after
  # changing them: https://github.com/ConnectingEurope/eInvoicing-EN16931/releases.
  @services_example Path.join(__DIR__, "invoice_ubl_example.xml")
  @goods_example Path.join(__DIR__, "invoice_ubl_goods_example.xml")

  setup do
    admin = admin_fixture()
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}

    invoice =
      Ash.Seed.update!(build_reverse_charge_invoice(org_id: scope.tenant), %{
        invoice_number: "FV/1/01/2026",
        ksef_number: "1234567890-20260115-6310EC800000-DA",
        ksef_invoice_checksum: "47DEQpj8HBSa-_TImW-5JCeuQeRkm5NMpJWZG3hSuFU",
        buyer_full_name: "Müller & Söhne GmbH",
        seller_account_number: "61-1090-1014 0000 0712 1981 2874",
        seller_account_swift: "WBKPPLPP",
        invoice_note: "Order <2026/7>"
      })

    %{invoice: invoice, scope: scope}
  end

  test "renders services with reverse charge", %{invoice: invoice, scope: scope} do
    assert {:ok, xml} = InvoiceUbl.render(invoice, scope: scope)
    assert xml == File.read!(@services_example)
  end

  test "renders goods sold at 0%, with the day and the country of their delivery", %{
    invoice: invoice,
    scope: scope
  } do
    [item] = invoice.sales_invoice_items

    Ash.Seed.update!(item, %{
      name: "Oak table",
      quantity: Decimal.new("2.5"),
      unit: "szt.",
      vat_rate: "0 WDT"
    })

    goods =
      Ash.Seed.update!(invoice, %{
        is_reverse_charge: false,
        buyer_address_country: "AT",
        payment_method: nil,
        payment_description: "Card & voucher"
      })

    assert {:ok, xml} = InvoiceUbl.render(goods, scope: scope)
    assert xml == File.read!(@goods_example)

    assert InvoiceUbl.render(%{goods | sale_date: nil}, scope: scope) == {:error, :incomplete}
  end

  test "keeps what the PDF tells the client about the payment and KSeF", %{
    invoice: invoice,
    scope: scope
  } do
    render = fn changes ->
      assert {:ok, xml} = InvoiceUbl.render(Map.merge(invoice, changes), scope: scope)
      xml
    end

    for method <- [:card, nil],
        do: assert(render.(%{payment_method: method}) =~ "PL61109010140000071219812874")

    details =
      render.(%{
        seller_account_bank_name: "Acme Bank",
        seller_account_description: "Use the EUR account",
        split_payment: true,
        is_cash_account: true,
        invoice_note: "pasted\vtext"
      })

    for text <- [
          "Acme Bank",
          "Use the EUR account",
          "Split payment",
          "metoda kasowa",
          "pastedtext"
        ],
        do: assert(details =~ text)

    offline =
      render.(%{ksef_number: nil, ksef_invoice_checksum: nil, ksef_offline_xml: "<Faktura/>"})

    assert offline =~ ~r"<cbc:URI>https://[^<]+/invoice/1234567890/15-01-2026/"
    refute render.(%{ksef_invoice_checksum: nil}) =~ "<cbc:URI>"
  end

  test "refuses other invoices with the reason", %{invoice: invoice, scope: scope} do
    for {change, reason} <- [
          {%{invoice_number: nil}, :draft},
          {%{ksef_invoice_kind: :kor}, :kind},
          {%{ksef_invoice_kind: :advance}, :kind},
          {%{paid_on: ~D[2026-01-15]}, :paid},
          {%{buyer_country: "US"}, :buyer_country},
          {%{buyer_country: "EL"}, :buyer_country},
          {%{buyer_id: "DE123456789"}, :buyer_vat_number},
          {%{is_reverse_charge: nil}, :reverse_charge},
          {%{seller_display_name: " "}, :incomplete}
        ] do
      assert {change, InvoiceUbl.render(Map.merge(invoice, change), scope: scope)} ==
               {change, {:error, reason}}
    end

    [item] = invoice.sales_invoice_items

    for {change, reason} <- [
          {%{vat_rate: "23"}, :vat_rate},
          {%{unit: "kg"}, {:unit, "kg"}},
          {%{discount: Decimal.new("5")}, :discount}
        ] do
      changed = Ash.Seed.update!(item, change)
      assert InvoiceUbl.render(invoice, scope: scope) == {:error, reason}
      Ash.Seed.update!(changed, Map.take(item, Map.keys(change)))
    end

    correction = build_reverse_charge_invoice(org_id: scope.tenant)
    Ash.Seed.update!(correction, %{ksef_invoice_kind: :kor, corrected_invoice_id: invoice.id})
    assert InvoiceUbl.render(invoice, scope: scope) == {:error, :corrected}
  end
end
