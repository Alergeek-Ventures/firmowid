defmodule FirmowidWeb.Guest.Controllers.ProFormaTest do
  @moduledoc "Saving a pro forma made without an account, and the switch that keeps these pages off."
  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures, only: [bank_account_fixture!: 2]

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Services.CostInvoiceBasePdf
  alias Firmowid.Invoicing.Types.GuestProForma
  alias Firmowid.Scope
  alias FirmowidWeb.Auth.Utilities.PendingAuthorization
  alias FirmowidWeb.Guest.Components.Pages
  alias FirmowidWeb.Guest.Utilities.Navigation, as: GuestNavigation

  test "a member saves the pro forma of their own company only", %{conn: conn} do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    own_nip = admin.member.organization.nip
    conn = log_in_user(conn, admin)

    foreign =
      conn
      |> get(GuestNavigation.keep_path(link("1111111111", own_nip)))
      |> post(GuestNavigation.save_path())

    assert html_response(foreign, 200) =~ "1111111111"
    assert [] = Invoicing.list_pro_formas!(scope: scope)

    own =
      conn
      |> get(GuestNavigation.keep_path(link(own_nip, "1111111111")))
      |> post(GuestNavigation.save_path())

    assert [%{number: "PF 7/12/2026"} = saved] = Invoicing.list_pro_formas!(scope: scope)
    assert redirected_to(own) =~ saved.id

    again =
      conn
      |> get(GuestNavigation.keep_path(link(own_nip, "1111111111")))
      |> post(GuestNavigation.save_path())

    assert html_response(again, 200) =~ Pages.number_in_use()
    assert [_only_one] = Invoicing.list_pro_formas!(scope: scope)
  end

  test "saving warns about a stranger's account and needs the permission and the same VAT status",
       %{conn: conn} do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    organization = admin.member.organization
    token = link(organization.nip, "1111111111")

    confirm =
      &(&1
        |> get(GuestNavigation.keep_path(token))
        |> get(GuestNavigation.save_path())
        |> html_response(200))

    assert conn |> log_in_user(admin) |> confirm.() =~ ~s(role="alert")
    bank_account_fixture!(admin, %{iban: "PL11114020040000300212345678"})
    refute conn |> log_in_user(admin) |> confirm.() =~ ~s(role="alert")

    employee =
      conn
      |> log_in_user(user_in_org_fixture(organization.id))
      |> get(GuestNavigation.keep_path(token))

    assert employee |> post(GuestNavigation.save_path()) |> html_response(200) =~
             Pages.not_permitted(organization)

    exempt =
      link(organization.nip, "1111111111", %{seller_is_vat_payer: false}, %{vat_rate: "zw"})

    assert conn
           |> log_in_user(admin)
           |> get(GuestNavigation.keep_path(exempt))
           |> post(GuestNavigation.save_path())
           |> html_response(200)

    assert [] = Invoicing.list_pro_formas!(scope: scope)
  end

  test "a small file with thousands of lines is stopped", %{conn: conn} do
    rows = String.duplicate("<FaWiersz/>", 26_000)

    xml =
      ~s(<Faktura xmlns="http://crd.gov.pl/wzor/2025/06/25/13775/"><Fa><P_2>FV 1</P_2>#{rows}</Fa></Faktura>)

    assert CostInvoiceBasePdf.Ksef.render(xml, 1) == {:error, :xslt_timeout}

    path = Briefly.create!(extname: ".xml")
    File.write!(path, "to nie faktura")
    upload = %Plug.Upload{path: path, filename: "faktura.xml"}

    assert conn
           |> post(GuestNavigation.e_invoice_path(), %{"plik" => upload})
           |> text_response(422) ==
             Pages.not_an_e_invoice()
  end

  test "a new account comes back to the pro forma once its company is founded", %{conn: conn} do
    conn =
      conn
      |> log_in_user(user_without_company_fixture())
      |> get(GuestNavigation.keep_path(link("6770012344", "1111111111")))
      |> get(GuestNavigation.save_path())

    assert redirected_to(conn) =~ "/organizacja"
    assert PendingAuthorization.return_path(conn) == GuestNavigation.save_path()
  end

  test "an AI client's request keeps its place, and no kept pro forma leaves none", %{conn: conn} do
    conn = log_in_user(conn, user_without_company_fixture())

    assert conn |> get(GuestNavigation.save_path()) |> PendingAuthorization.return_path() == nil

    connecting =
      conn
      |> PendingAuthorization.put(%{name: "ChatGPT", app: :chatgpt}, "/oauth/authorize")
      |> get(GuestNavigation.keep_path(link("6770012344", "1111111111")))
      |> get(GuestNavigation.save_path())

    assert PendingAuthorization.return_path(connecting) == "/oauth/authorize"
  end

  test "nothing answers while the tools are off", %{conn: conn} do
    Application.put_env(:firmowid, :guest_tools_enabled, false)
    on_exit(fn -> Application.put_env(:firmowid, :guest_tools_enabled, true) end)

    for path <- [
          GuestNavigation.e_invoice_path(),
          GuestNavigation.save_path(),
          GuestNavigation.pro_forma_path("x")
        ] do
      assert conn |> get(path) |> response(404)
    end

    assert conn |> post(GuestNavigation.e_invoice_path()) |> response(404)

    assert conn
           |> post("/mcp-bez-konta", %{"jsonrpc" => "2.0", "id" => 1, "method" => "ping"})
           |> response(404)
  end

  test "a batch of calls is refused", %{conn: conn} do
    batch = Jason.encode!([%{"jsonrpc" => "2.0", "id" => 1, "method" => "ping"}])

    assert conn
           |> put_req_header("content-type", "application/json")
           |> post("/mcp-bez-konta", batch)
           |> response(400)
  end

  defp link(seller_nip, buyer_nip, changes \\ %{}, item_changes \\ %{}) do
    data =
      Map.merge(
        %{
          number: "PF 7/12/2026",
          issue_date: ~D[2026-12-28],
          due_date: ~D[2027-01-11],
          seller_name: "Pracownia Modrzew",
          seller_nip: seller_nip,
          seller_address: "ul. Leśna 1, 30-001 Kraków",
          seller_account_number: "11114020040000300212345678",
          buyer_name: "Studio Trzy Okna sp. z o.o.",
          buyer_nip: buyer_nip,
          buyer_address: "ul. Polna 2, 00-001 Warszawa",
          items: [Map.merge(%{name: "Projekt logo", quantity: 1, unit_price: 2000}, item_changes)]
        },
        changes
      )

    {:ok, guest} = Ash.Type.cast_input(GuestProForma, data)

    {:ok, token} = GuestNavigation.token(guest)
    token
  end
end
