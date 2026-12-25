defmodule Firmowid.Invoicing.Services.InvoiceUblTest do
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.Ksef.KsefTestHelpers, only: [build_reverse_charge_invoice: 1]

  alias Firmowid.Invoicing.Services.InvoiceUbl
  alias Firmowid.Scope

  # The official EN 16931 rules and the UBL 2.1 schema accept this file. Validate it again after
  # changing it: https://github.com/ConnectingEurope/eInvoicing-EN16931/releases.
  @example Path.join(__DIR__, "invoice_ubl_example.xml")

  setup do
    admin = admin_fixture()
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}

    invoice =
      Ash.Seed.update!(build_reverse_charge_invoice(org_id: scope.tenant), %{
        invoice_number: "FV/1/01/2026",
        ksef_number: "1234567890-20260115-6310EC800000-DA",
        buyer_full_name: "Müller & Söhne GmbH",
        seller_account_number: "61-1090-1014 0000 0712 1981 2874"
      })

    %{invoice: invoice, scope: scope}
  end

  test "renders a reverse-charge invoice for an EU company", %{invoice: invoice, scope: scope} do
    assert {:ok, xml} = InvoiceUbl.render(invoice, scope: scope)
    assert xml == File.read!(@example)
  end

  test "refuses other invoices", %{invoice: invoice, scope: scope} do
    for change <- [
          %{ksef_invoice_kind: :kor},
          %{ksef_invoice_kind: :advance},
          %{is_reverse_charge: nil},
          %{buyer_country: "US"},
          %{buyer_country: "EL"},
          %{buyer_id: "DE123456789"},
          %{seller_display_name: " "},
          %{paid_on: ~D[2026-01-15]},
          %{invoice_number: nil}
        ] do
      assert {change, InvoiceUbl.render(Map.merge(invoice, change), scope: scope)} ==
               {change, {:error, :unsupported}}
    end

    [item] = invoice.sales_invoice_items
    Ash.Seed.update!(item, %{vat_rate: "23"})
    assert InvoiceUbl.render(invoice, scope: scope) == {:error, :unsupported}
  end
end
