defmodule Firmowid.Ksef.Workers.BackfillCostInvoiceSaleDateWorkerTest do
  @moduledoc false

  use Firmowid.DataCase, async: true

  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures

  alias Firmowid.Blobs
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Ksef.Workers.BackfillCostInvoiceSaleDateWorker
  alias Firmowid.Scope

  @issue_date ~D[2026-02-05]

  test "takes the sale date from the XML, but leaves an invoice that states its own" do
    user = admin_fixture()
    organization_id = user.member.organization_id
    scope = %Scope{actor: user, tenant: organization_id}

    line_dated =
      insert_invoice!(scope, """
      <FaWiersz>
        <NrWierszaFa>1</NrWierszaFa>
        <P_6A>2026-01-31</P_6A>
        <P_7>Usługa</P_7>
        <P_8B>1</P_8B>
        <P_9A>123.45</P_9A>
      </FaWiersz>
      """)

    stated = insert_invoice!(scope, "<P_6>#{@issue_date}</P_6>")

    Oban.Testing.with_testing_mode(:manual, fn ->
      capture_log(fn ->
        assert :ok = perform_job(BackfillCostInvoiceSaleDateWorker, %{})
      end)

      %{worker: worker} =
        AshOban.Info.oban_scheduled_action(Firmowid.Taxes.TaxYear, :save_forecasts)

      assert_enqueued(worker: worker, args: %{"tenant" => organization_id})
    end)

    assert reload!(line_dated, scope).sale_date == ~D[2026-01-31]
    assert reload!(stated, scope).sale_date == @issue_date
  end

  defp insert_invoice!(scope, fa_elements) do
    {:ok, path} = Briefly.create(extname: ".xml")
    File.write!(path, invoice_xml(fa_elements))
    {:ok, blob} = Blobs.create_blob(path, "application/xml", "faktura.xml", scope: scope)

    Ash.Seed.seed!(CostInvoice, %{
      seller: "Acme Sp. z o.o.",
      seller_display_name: "Acme",
      seller_address: "ul. Przykładowa 1, 00-001 Warszawa",
      sale_date: @issue_date,
      issue_date: @issue_date,
      due_date: @issue_date,
      amount: Money.new!("PLN", "-123.45"),
      description: "Zakup usługi",
      invoice_identifier: "FV/#{System.unique_integer([:positive])}/2026",
      skip_invoicing: false,
      organization_id: scope.tenant,
      blob_id: blob.id,
      ksef_number: "KSEF-#{System.unique_integer([:positive])}",
      ksef_permanent_storage_date: ~N[2026-02-05 12:00:00],
      ksef_downloaded_at: DateTime.utc_now()
    })
  end

  defp reload!(invoice, scope) do
    {:ok, invoice} = Invoicing.get_cost_invoice(invoice.id, scope: scope)
    invoice
  end

  defp invoice_xml(fa_elements) do
    """
    <?xml version="1.0" encoding="utf-8"?>
    <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
      <Podmiot1>
        <DaneIdentyfikacyjne>
          <NIP>1234567890</NIP>
          <Nazwa>Acme Sp. z o.o.</Nazwa>
        </DaneIdentyfikacyjne>
        <Adres>
          <KodKraju>PL</KodKraju>
          <AdresL1>ul. Przykładowa 1, 00-001 Warszawa</AdresL1>
        </Adres>
      </Podmiot1>
      <Fa>
        <KodWaluty>PLN</KodWaluty>
        <P_1>#{@issue_date}</P_1>
        <P_2>FV/1/2026</P_2>
        <P_15>123.45</P_15>
        <RodzajFaktury>VAT</RodzajFaktury>
        #{fa_elements}
      </Fa>
    </Faktura>
    """
  end
end
