defmodule Firmowid.Ksef.Workers.BackfillCostInvoiceSplitPaymentWorkerTest do
  use Firmowid.DataCase, async: true

  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures

  alias Firmowid.Blobs.Blob
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Ksef.Workers.BackfillCostInvoiceSplitPaymentWorker
  alias Firmowid.Repo
  alias Firmowid.S3Client

  @seller "61109010140000071219812874"
  @factor "50102013300000210201234567"

  test "fills only what is empty, and leaves an invoice whose file is missing or unreadable" do
    admin = admin_fixture()
    org_id = admin.member.organization_id
    reload = &Ash.reload!(&1, actor: admin, tenant: org_id)

    xml = paid_to_factor()
    empty = invoice!(org_id, xml, %{})
    known = invoice!(org_id, xml, %{split_payment: false, account_is_factors: false})
    unreadable = invoice!(org_id, "not an invoice", %{})
    missing = invoice!(org_id, nil, %{})

    # The XML parser logs what it cannot read.
    capture_log(fn -> assert :ok = BackfillCostInvoiceSplitPaymentWorker.perform(%Oban.Job{}) end)

    assert %{split_payment: true, account_is_factors: true, account_number: @factor} =
             empty = reload.(empty)

    assert Decimal.eq?(empty.paid_before_issue, 100)

    assert %{split_payment: false, account_is_factors: false, account_number: @seller} =
             known = reload.(known)

    assert Decimal.eq?(known.paid_before_issue, 100)

    for invoice <- [unreadable, missing] do
      assert %{
               split_payment: nil,
               paid_before_issue: nil,
               account_is_factors: nil,
               account_number: @seller
             } =
               reload.(invoice)
    end
  end

  test "a retry fills in full what a run that failed in the middle left" do
    admin = admin_fixture()
    org_id = admin.member.organization_id
    reload = &Ash.reload!(&1, actor: admin, tenant: org_id)

    before = invoice!(org_id, paid_to_factor(), %{issue_date: ~D[2026-12-03]})
    # S3 answers nothing for an address with a space.
    failing = invoice!(org_id, nil, %{issue_date: ~D[2026-12-02]}, "#{org_id}/not found.xml")
    # Only one of the values is known: the other two must not be skipped.
    half = invoice!(org_id, paid_to_factor(), %{issue_date: ~D[2026-12-01], split_payment: true})

    capture_log(fn ->
      assert {:error, "S3 did not return 1" <> _} =
               BackfillCostInvoiceSplitPaymentWorker.perform(%Oban.Job{})
    end)

    assert %{
             split_payment: nil,
             paid_before_issue: nil,
             account_is_factors: nil,
             account_number: @seller
           } =
             reload.(failing)

    path = "#{org_id}/found.xml"
    S3Client.upload_binary!(paid_to_factor(), path)

    Repo.query!(
      "UPDATE blobs SET blob_path = $1 WHERE id = $2",
      [path, Ecto.UUID.dump!(failing.blob_id)],
      skip_organization_id: true
    )

    assert :ok = BackfillCostInvoiceSplitPaymentWorker.perform(%Oban.Job{})

    for invoice <- [before, failing, half] do
      assert %{split_payment: true, account_is_factors: true, account_number: @factor} =
               invoice = reload.(invoice)

      assert Decimal.eq?(invoice.paid_before_issue, 100)
    end
  end

  defp invoice!(org_id, content, attrs, path \\ nil) do
    path = path || "#{org_id}/#{Ash.UUIDv7.generate()}.xml"
    if content, do: S3Client.upload_binary!(content, path)

    blob =
      Ash.Seed.seed!(Blob, %{
        organization_id: org_id,
        blob_path: path,
        original_filename: "faktura.xml",
        blob_checksum: path,
        content_type: "application/xml"
      })

    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(
        %{
          organization_id: org_id,
          blob_id: blob.id,
          ksef_number: Ash.UUIDv7.generate(),
          invoice_identifier: "FV/1",
          issue_date: ~D[2026-12-01],
          account_number: @seller,
          amount: Money.new!(:PLN, "-100")
        },
        attrs
      )
    )
  end

  defp paid_to_factor do
    xml(
      "<Zaplacono>1</Zaplacono>",
      "<RachunekBankowyFaktora><NrRB>#{@factor}</NrRB></RachunekBankowyFaktora>"
    )
  end

  defp xml(paid, factor) do
    """
    <Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/">
      <Podmiot1><DaneIdentyfikacyjne><NIP>1234563218</NIP><Nazwa>Acme</Nazwa></DaneIdentyfikacyjne></Podmiot1>
      <Fa>
        <KodWaluty>PLN</KodWaluty><P_1>2026-12-01</P_1><P_2>FV/1</P_2><P_15>100.00</P_15>
        <Adnotacje><P_18A>1</P_18A></Adnotacje>
        <RodzajFaktury>VAT</RodzajFaktury>
        <Platnosc>#{paid}<RachunekBankowy><NrRB>#{@seller}</NrRB></RachunekBankowy>#{factor}</Platnosc>
      </Fa>
    </Faktura>
    """
  end
end
