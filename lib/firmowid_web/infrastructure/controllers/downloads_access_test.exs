defmodule FirmowidWeb.Infrastructure.Controllers.DownloadsAccessTest do
  @moduledoc false
  # Cross-feature download table: the Picture and FileDownload controllers live
  # here, and one file avoids scattering the same foreign-admin setup across
  # every feature. Cost-invoice PDFs are not repeated: their foreign and
  # employee refusals are covered in cost_invoices/controllers/pdf_test.exs.

  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.InvoicingFixtures

  alias Firmowid.Blobs
  alias Firmowid.Blobs.Blob
  alias Firmowid.Blobs.PictureVariants
  alias Firmowid.Delegations.Delegation
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Payroll.UserEmploymentContract
  alias Firmowid.Repo
  alias Firmowid.S3Client
  alias Firmowid.Scope
  alias Firmowid.Test.Support.FakeSettlementPdfRenderer
  alias Firmowid.Timetracker.HoursRecord

  # Gotenberg is not available in CI, so rendering is stubbed with a fixed PDF body.
  setup do
    config = Application.fetch_env!(:firmowid, :gotenberg)
    Application.put_env(:firmowid, :gotenberg, Keyword.put(config, :plug, {Req.Test, :gotenberg}))

    previous_renderer = Application.get_env(:firmowid, :settlement_pdf_renderer)
    Application.put_env(:firmowid, :settlement_pdf_renderer, FakeSettlementPdfRenderer)

    on_exit(fn ->
      Application.put_env(:firmowid, :gotenberg, config)

      if previous_renderer,
        do: Application.put_env(:firmowid, :settlement_pdf_renderer, previous_renderer),
        else: Application.delete_env(:firmowid, :settlement_pdf_renderer)
    end)

    Req.Test.stub(:gotenberg, fn conn ->
      Plug.Conn.send_resp(conn, 200, "%PDF-1.4 stubbed download")
    end)

    :ok
  end

  test "sales invoice PDF: foreign admin gets 404, owner admin gets the PDF" do
    owner = admin_fixture()
    organization_id = owner.member.organization_id

    invoice =
      seed_sales_invoice!(
        %{
          invoice_number: "FV/MARKER/1",
          buyer_full_name: "Marker Buyer",
          buyer_display_name: "Marker Buyer",
          seller_display_name: "Acme Sp. z o.o.",
          sale_date: ~D[2026-03-05],
          issue_date: ~D[2026-03-05],
          due_date: ~D[2026-03-19],
          payment_method: :transfer,
          currency: "PLN",
          buyer_type: :company,
          sales_invoice_items: [
            %{
              name: "Marker service",
              quantity: Decimal.new(1),
              unit: "szt.",
              unit_price: Decimal.new(100),
              vat_rate: "23"
            }
          ]
        },
        scope: Scope.new!(owner, organization_id)
      )

    for {path, disposition} <- [{"pobierz", "attachment"}, {"pdf", "inline"}] do
      path = "/sprzedazowe/#{invoice.id}/#{path}"

      foreign = admin_fixture() |> conn_for() |> get(path)
      assert foreign.status == 404
      refute foreign.resp_body =~ "FV/MARKER/1"
      refute foreign.resp_body =~ "Marker Buyer"

      own = owner |> conn_for() |> get(path)
      assert own.status == 200
      assert own.resp_body =~ "%PDF-"
      assert get_resp_header(own, "content-type") == ["application/pdf"]
      assert [^disposition <> _] = get_resp_header(own, "content-disposition")
    end
  end

  test "employment contract: own employee and admin get it, colleague and foreign admin do not" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    employee = user_in_org_fixture(organization_id, %{name: "Jan Kowalski"})
    colleague = user_in_org_fixture(organization_id, %{name: "Anna Nowak"})
    marker = "employment-contract-marker-#{System.unique_integer([:positive])}"

    blob =
      create_blob_file!(admin, marker, "umowa.pdf", "application/pdf")

    contract =
      Ash.Seed.seed!(UserEmploymentContract, %{
        organization_id: organization_id,
        member_id: employee.member.id,
        blob_id: blob.id,
        starts_at: ~D[2026-01-01],
        contract_type: :uop,
        salary: Money.new!(:PLN, 100),
        status: :active
      })

    path = "/zarzadzanie/umowy/#{contract.id}"

    for {label, actor} <- [{"own employee", employee}, {"organization admin", admin}] do
      conn = actor |> conn_for() |> get(path)
      assert conn.status == 200, label
      assert conn.resp_body =~ marker, label
    end

    denied = [
      {"colleague employee", colleague, "/ustawienia/profil"},
      {"foreign admin", admin_fixture(), "/zarzadzanie/pracownicy"}
    ]

    for {label, actor, return_to} <- denied do
      conn = actor |> conn_for() |> get(path)
      assert redirected_to(conn) == return_to, label
      refute conn.resp_body =~ marker, label
    end
  end

  test "picture: foreign admin gets 404, owner admin gets the stored copy" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    blob =
      Ash.Seed.seed!(Blob, %{
        blob_path: "#{organization_id}/avatar-marker.png",
        blob_checksum: "avatar-marker-#{System.unique_integer([:positive])}",
        original_filename: "avatar-marker.png",
        organization_id: organization_id,
        placeholder: "data:image/webp;base64,eA=="
      })

    webp = "webp-copy-marker-#{System.unique_integer([:positive])}"

    %Req.Response{status: 200} =
      S3Client.upload_binary!(webp, PictureVariants.object_key(blob, 96), content_type: "image/webp")

    path = "/obrazy/#{blob.id}/96"

    foreign = admin_fixture() |> conn_for() |> get(path)
    assert foreign.status == 404
    assert foreign.resp_body == ""

    own = admin |> conn_for() |> get(path)
    assert own.status == 200
    assert own.resp_body == webp
    assert get_resp_header(own, "content-type") == ["image/webp"]
  end

  test "month download: the owner admin gets their own organization’s document for the month" do
    admin = admin_fixture()
    marker = "month-download-marker-#{System.unique_integer([:positive])}"

    seed_month_document!(admin, marker)

    query = month_download_query()

    own = admin |> conn_for() |> get("/pobierz-miesiac?" <> query)
    assert own.status == 200
    assert own.resp_body =~ "month_marker_seller"

    assert {:ok, entries} = :zip.extract(own.resp_body, [:memory])
    assert [{entry_name, entry_body}] = entries
    assert to_string(entry_name) =~ "month_marker_seller"
    assert entry_body =~ marker
  end

  test "month download: a foreign admin gets an empty zip, whatever organization params say" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    marker = "month-download-marker-#{System.unique_integer([:positive])}"

    seed_month_document!(admin, marker)

    query = month_download_query()

    # No organization parameter exists on this route; sending one must not
    # unlock another organization’s month.
    foreign =
      admin_fixture()
      |> conn_for()
      |> get("/pobierz-miesiac?" <> query <> "&organizacja=" <> organization_id)

    assert foreign.status == 200
    assert {:ok, []} = :zip.extract(foreign.resp_body, [:memory])
    refute foreign.resp_body =~ "month_marker_seller"
    refute foreign.resp_body =~ marker
  end

  test "hours record download: the record’s employee gets it, a foreign admin does not" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    employee = user_in_org_fixture(organization_id, %{name: "Jan Kowalski"})
    marker = "hours-record-marker-#{System.unique_integer([:positive])}"

    blob = create_blob_file!(admin, marker, "ewidencja.pdf", "application/pdf")

    record =
      Repo.insert!(
        %HoursRecord{
          id: Ash.UUIDv7.generate(),
          member_id: employee.member.id,
          blob_id: blob.id,
          month: 4,
          year: 2026,
          number_of_hours: 8,
          organization_id: organization_id
        },
        skip_organization_id: true
      )

    path = "/czasosledz/ewidencja/#{record.id}"

    own = employee |> conn_for() |> get(path)
    assert own.status == 200
    assert own.resp_body =~ marker

    foreign = admin_fixture() |> conn_for() |> get(path)
    assert redirected_to(foreign) == "/czasosledz"
    refute foreign.resp_body =~ marker
  end

  test "delegation order: owner admin gets it, foreign admin and employee are refused" do
    admin = admin_fixture(%{plan: :firma})
    organization_id = admin.member.organization_id

    employee =
      user_in_org_fixture(organization_id, %{role: :employee, name: "Delegowana Osoba"})

    delegation =
      Ash.Seed.seed!(Delegation, %{
        organization_id: organization_id,
        member_id: employee.member.id,
        title: "Wyiazd sluzbowy",
        billing_month: ~D[2026-08-01],
        destination: "Krakow",
        transport_types: [:railway],
        purpose: "Spotkanie z klientem",
        expected_cost: Money.new(:PLN, 100),
        advance_amount: Money.new(:PLN, 0),
        start_date: ~D[2026-08-10],
        end_date: ~D[2026-08-11],
        status: :in_progress,
        reference: "ORD-MARKER-2026-1"
      })

    path = "/zarzadzanie/pracownicy/#{employee.member.id}/delegacje/#{delegation.reference}/pdf"

    own = admin |> conn_for() |> get(path)
    assert own.status == 200
    assert own.resp_body == "%PDF-1.4 stubbed download"

    denied = [
      {"foreign admin", admin_fixture()},
      {"same-organization employee", employee}
    ]

    for {label, actor} <- denied do
      conn = actor |> conn_for() |> get(path)
      assert redirected_to(conn) == "/zarzadzanie/pracownicy", label
      refute conn.resp_body =~ "%PDF-1.4 stubbed download", label
    end
  end

  test "delegation settlement: foreign admin gets 404, the employee gets the settlement" do
    employee = user_fixture()
    organization_id = employee.member.organization_id

    delegation =
      Ash.Seed.seed!(Delegation, %{
        organization_id: organization_id,
        member_id: employee.member.id,
        title: "Wyiazd sluzbowy",
        billing_month: ~D[2026-08-01],
        destination: "Krakow",
        transport_types: [:railway],
        purpose: "Spotkanie z klientem",
        expected_cost: Money.new(:PLN, 100),
        advance_amount: Money.new(:PLN, 50),
        start_date: ~D[2026-08-10],
        end_date: ~D[2026-08-11],
        status: :awaiting_signature,
        settlement_sequence: 1,
        settlement_year: 2026,
        settlement_prepared_at: ~U[2026-08-12 09:00:00Z],
        reference: "SET-MARKER-2026-1"
      })

    path = "/delegacje/#{delegation.reference}/rozliczenie/pobierz"

    foreign = admin_fixture() |> conn_for() |> get(path)
    assert foreign.status == 404
    assert foreign.resp_body == "Nie znaleziono rozliczenia."

    own = employee |> conn_for() |> get(path)
    assert own.status == 200
    assert own.resp_body == "%PDF-1.4 test settlement"
  end

  defp seed_month_document!(admin, marker) do
    blob = create_blob_file!(admin, marker, "faktura.xml", "application/xml")

    Ash.Seed.seed!(CostInvoice, %{
      seller: "Month Marker Seller",
      seller_display_name: "Month Marker Seller",
      invoice_identifier: "CI-MONTH-MARKER",
      description: "Month download fixture",
      sale_date: ~D[2026-03-10],
      issue_date: ~D[2026-03-10],
      due_date: ~D[2026-03-24],
      amount: Money.new!("PLN", Decimal.new("-100.00")),
      organization_id: admin.member.organization_id,
      blob_id: blob.id
    })
  end

  defp month_download_query do
    "miesiac=2026-03-10&dolacz_ksef=tak&dolacz_cyfrowe=nie&dolacz_zdjecia=nie" <>
      "&dolacz_sprzedazowe=nie&dolacz_komentarz_wewnetrzny=nie"
  end

  defp conn_for(user), do: log_in_user(build_conn(), user)

  defp create_blob_file!(user, content, filename, content_type) do
    path = Briefly.create!(extname: Path.extname(filename))
    File.write!(path, content)

    {:ok, blob} =
      Blobs.create_blob(path, content_type, filename, scope: Scope.new!(user, user.member.organization_id))

    blob
  end
end
