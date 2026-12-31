defmodule FirmowidWeb.Invoicing.Controllers.KsefXmlTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: false
  use Oban.Testing, repo: Firmowid.Repo, prefix: "oban"

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Blobs
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.KsefTestHelpers
  alias Firmowid.Ksef.Workers.SubmissionWorker
  alias Firmowid.Ksef.Workers.UpoWorker
  alias Firmowid.Scope
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  @xml ~s(\uFEFF<?xml version="1.0" encoding="utf-8"?>\r\n<Faktura>zażółć</Faktura>\n)

  setup do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    invoice =
      [org_id: organization_id]
      |> KsefTestHelpers.build_reverse_charge_invoice()
      |> Ash.Seed.update!(%{ksef_number: ksef_number(), buyer_country: "PL"})

    %{admin: admin, organization_id: organization_id, invoice: invoice}
  end

  test "a sales invoice comes from KSeF unchanged and is asked for once", %{
    conn: conn,
    admin: admin,
    organization_id: organization_id,
    invoice: invoice
  } do
    connect_to_ksef!(organization_id)
    test = self()

    Req.Test.stub(:ksef_api, fn conn ->
      send(test, {:asked, conn.request_path})

      conn
      |> Plug.Conn.put_resp_header("x-ms-meta-hash", Base.encode64(:crypto.hash(:sha256, @xml)))
      |> Plug.Conn.send_resp(200, @xml)
    end)

    path = Navigation.ksef_xml_path(invoice)
    employee = user_fixture(%{role: :employee, organization_id: organization_id})

    for user <- [admin_fixture(), employee],
        do: assert(conn |> log_in_user(user) |> get(path) |> response(404))

    refute_received {:asked, _path}

    conn = log_in_user(conn, admin)

    for _download <- 1..2 do
      download = get(conn, path)
      assert response(download, 200) == @xml
      assert [disposition] = get_resp_header(download, "content-disposition")
      assert disposition =~ "attachment"
      assert disposition =~ invoice.ksef_number <> ".xml"
    end

    assert_received {:asked, asked_path}
    assert String.ends_with?(asked_path, "/invoices/ksef/" <> invoice.ksef_number)
    refute_received {:asked, _path}
  end

  test "the UPO of an accepted invoice is kept, and failing to fetch it leaves the invoice accepted",
       %{
         conn: conn,
         admin: admin,
         organization_id: organization_id,
         invoice: invoice
       } do
    path = Navigation.sales_invoice_upo_path(invoice)
    # Sent with another program.
    assert conn |> log_in_user(admin) |> get(path) |> response(404)

    connect_to_ksef!(organization_id)
    ksef_number = invoice.ksef_number

    invoice =
      Ash.Seed.update!(invoice, %{
        ksef_number: nil,
        ksef_session_reference_number: "SESSION-REF",
        ksef_invoice_checksum: "pending_ref:INVOICE-REF",
        locked_at: DateTime.utc_now(:second)
      })

    upo_path = "/sessions/SESSION-REF/invoices/ksef/#{ksef_number}/upo"

    Req.Test.stub(:ksef_api, fn conn ->
      if String.ends_with?(conn.request_path, upo_path),
        do: Plug.Conn.send_resp(conn, 503, ""),
        else:
          Req.Test.json(conn, %{
            "status" => %{"code" => 200},
            "ksefNumber" => ksef_number,
            "invoiceHash" => "hash"
          })
    end)

    args = %{"organization_id" => organization_id, "sales_invoice_id" => invoice.id}

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert :ok =
               perform_job(
                 SubmissionWorker,
                 Map.merge(args, %{
                   "action" => "verify",
                   "session_reference" => "SESSION-REF",
                   "invoice_reference" => "INVOICE-REF"
                 })
               )

      assert_enqueued(worker: UpoWorker, args: args)
    end)

    assert {:error, :unavailable} = perform_job(UpoWorker, args)

    scope = Scope.new!(admin, organization_id)

    assert %{ksef_number: ^ksef_number, ksef_submission_status: :submitted} =
             SalesInvoice.by_id!(invoice.id, scope: scope, load: [:ksef_submission_status])

    Req.Test.stub(:ksef_api, fn conn ->
      true = String.ends_with?(conn.request_path, upo_path)

      conn
      |> Plug.Conn.put_resp_header("x-ms-meta-hash", Base.encode64(:crypto.hash(:sha256, @xml)))
      |> Plug.Conn.send_resp(200, @xml)
    end)

    assert :ok = perform_job(UpoWorker, args)

    # From now on KSeF is not asked.
    Req.Test.stub(:ksef_api, &Plug.Conn.send_resp(&1, 503, ""))
    download = conn |> log_in_user(admin) |> get(path)
    assert response(download, 200) == @xml
    assert [disposition] = get_resp_header(download, "content-disposition")
    assert disposition =~ "UPO-#{ksef_number}.xml"

    employee = user_fixture(%{role: :employee, organization_id: organization_id})

    for user <- [admin_fixture(), employee],
        do: assert(conn |> log_in_user(user) |> get(path) |> response(404))
  end

  test "a cost invoice gives the file fetched from KSeF, also without a connection", %{
    conn: conn,
    admin: admin,
    organization_id: organization_id
  } do
    path = Briefly.create!(extname: ".xml")
    File.write!(path, @xml)
    scope = Scope.new!(admin, organization_id)
    {:ok, blob} = Blobs.create_blob(path, "application/xml", "invoice.xml", scope: scope)

    invoice =
      Ash.Seed.seed!(CostInvoice, %{
        seller: "Acme",
        seller_display_name: "Acme",
        seller_nip: "1234567890",
        invoice_identifier: "FV/1/2026",
        description: "Sample invoice",
        ksef_number: ksef_number(),
        blob_id: blob.id,
        issue_date: Date.utc_today(),
        sale_date: Date.utc_today(),
        amount: Money.new!(:PLN, -100),
        organization_id: organization_id
      })

    path = Navigation.ksef_xml_path(invoice)
    assert conn |> log_in_user(admin) |> get(path) |> response(200) == @xml

    employee = user_fixture(%{role: :employee, organization_id: organization_id})

    for user <- [admin_fixture(), employee],
        do: assert(conn |> log_in_user(user) |> get(path) |> response(404))

    # Without its file the page opens, and fetches the file once KSeF is connected.
    Ash.Seed.update!(invoice, %{blob_id: nil})
    Blobs.destroy_blob!(blob, scope: scope)
    conn = log_in_user(conn, admin)
    assert {:ok, view, _html} = live(conn, ~p"/kosztowe/#{invoice.id}")
    refute has_element?(view, "#invoice-actions-menu")

    connect_to_ksef!(organization_id)
    stub_document()
    assert {:ok, view, _html} = live(conn, ~p"/kosztowe/#{invoice.id}")
    assert has_element?(view, "#invoice-actions-menu a[href*='ksef.mf.gov.pl/invoice/']")
  end

  test "a failure tells its reason and leaves nothing stored", %{
    conn: conn,
    admin: admin,
    organization_id: organization_id,
    invoice: invoice
  } do
    conn = log_in_user(conn, admin)
    path = Navigation.ksef_xml_path(invoice)

    assert conn |> get(path) |> response(409)

    connect_to_ksef!(organization_id)

    for {ksef_status, status} <- [{429, 429}, {403, 403}, {503, 503}, {400, 502}] do
      Req.Test.stub(:ksef_api, &Plug.Conn.send_resp(&1, ksef_status, ""))
      assert {ksef_status, get(conn, path).status} == {ksef_status, status}
    end

    # A document cut short, and a page answered in its place, without the hash.
    stub_document("<Faktura>")
    assert conn |> get(path) |> response(502)

    Req.Test.stub(:ksef_api, &Plug.Conn.send_resp(&1, 200, "<html>"))
    assert conn |> get(path) |> response(502)
  end

  test "the download window offers the document of the invoice or its correction and words a failure",
       %{conn: conn, admin: admin, organization_id: organization_id, invoice: invoice} do
    correction =
      [org_id: organization_id]
      |> KsefTestHelpers.build_reverse_charge_invoice()
      |> Ash.Seed.update!(%{ksef_number: ksef_number(), corrected_invoice_id: invoice.id})

    conn = log_in_user(conn, admin)
    form = "#invoice-download-modal-sales-download-#{invoice.id}-form"
    button = "#download-btn-sales-download-#{invoice.id}"

    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")
    view |> form(form) |> render_change(%{download: %{file: "ksef"}})

    assert has_element?(
             view,
             "#{button}[data-download-url='#{Navigation.ksef_xml_path(invoice)}']"
           )

    view |> form(form) |> render_change(%{download: %{ksef_document: correction.id}})

    assert has_element?(
             view,
             "#{button}[data-download-url='#{Navigation.ksef_xml_path(correction)}']"
           )

    # Neither was sent from Firmowid; then the invoice was.
    view |> form(form) |> render_change(%{download: %{file: "upo", ksef_document: invoice.id}})
    assert has_element?(view, "#{form} [role=status]")
    assert has_element?(view, "#{button}[disabled]")

    Ash.Seed.update!(invoice, %{ksef_session_reference_number: "SESSION-REF"})
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")
    view |> form(form) |> render_change(%{download: %{file: "upo"}})

    assert has_element?(
             view,
             "#{button}[data-download-url='#{Navigation.sales_invoice_upo_path(invoice)}']:not([disabled])"
           )

    view
    |> with_target("[data-phx-component]:has(> #invoice-download-modal-sales-download-#{invoice.id})")
    |> render_hook("pdf-download-error", %{status: 429})

    assert has_element?(view, "#{form} [role=alert]")

    Ash.Seed.update!(invoice, %{ksef_number: nil})
    Ash.Seed.update!(correction, %{ksef_number: nil})
    {:ok, view, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")
    refute has_element?(view, "#{form} input[type=radio]")
  end

  defp connect_to_ksef!(organization_id) do
    Ash.Seed.seed!(Credential, %{
      organization_id: organization_id,
      status: :working,
      auth_type: :token,
      credentials: "token"
    })

    Cachex.put(:ksef, {:access_token, organization_id}, "access-token")
  end

  # KSeF states the hash of @xml.
  defp stub_document(body \\ @xml) do
    Req.Test.stub(:ksef_api, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("x-ms-meta-hash", Base.encode64(:crypto.hash(:sha256, @xml)))
      |> Plug.Conn.send_resp(200, body)
    end)
  end

  defp ksef_number,
    do: "1234567890-20260105-#{12 |> :crypto.strong_rand_bytes() |> Base.encode16() |> binary_part(0, 12)}-AB"
end
