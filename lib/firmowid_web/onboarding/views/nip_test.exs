defmodule FirmowidWeb.Onboarding.Views.NipTest do
  use FirmowidWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Firmowid.AccountsFixtures
  alias Firmowid.Core
  alias Firmowid.Core.Services.CompanyLookupRateLimiter
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @moduletag capture_log: true
  @path "/rejestracja/nip"
  @found_nip "9991792098"
  @unknown_nip "1234563218"

  setup do
    # The visitors of the tests share one address, and its limit.
    :ets.delete_all_objects(CompanyLookupRateLimiter)

    # The activity of the found company is already in the cache, so only the VAT white list is asked.
    scope = %Scope{actor: %SystemActor{org_id: nil, role: :company_lookup}, tenant: nil}

    Core.register_company!(
      %{nip: @found_nip, name: "Acme Sp. z o.o.", pkd: "62.01.Z", pkd_name: "Programowanie"},
      scope: scope
    )

    Req.Test.stub(:nip_api, fn conn ->
      subject =
        if conn.request_path =~ @found_nip do
          %{
            "name" => "Acme Sp. z o.o.",
            "workingAddress" => "ul. Przykładowa 1, 00-001 Warszawa",
            "statusVat" => "Czynny"
          }
        end

      Req.Test.json(conn, %{"result" => %{"subject" => subject}})
    end)

    :ok
  end

  defp type_nip(view, nip) do
    view |> form("#nip-form", %{nip: nip}) |> render_change()
    render_async(view)
  end

  defp notice_kind(view, region) do
    case view
         |> element("#nip-#{region} [data-kind]")
         |> render()
         |> then(&Regex.run(~r/data-kind="(\w+)"/, &1)) do
      [_match, kind] -> kind
      nil -> nil
    end
  end

  defp drafts, do: Core.read_onboarding_drafts!(authorize?: false)

  defp visitor do
    conn = get(build_conn(), @path)
    {recycle(conn), get_session(conn, "onboarding_draft_token")}
  end

  test "a NIP with a wrong check digit is an error and the step cannot be passed" do
    {:ok, view, _html} = live(build_conn(), @path)

    type_nip(view, "9991792099")

    assert notice_kind(view, "alert") == "error"
    assert has_element?(view, "#nip-form button[type=submit][disabled]")

    view |> element("#nip-form") |> render_submit()
    assert drafts() == []
  end

  test "a NIP the registers do not know leaves the fields to fill in by hand" do
    {:ok, view, _html} = live(build_conn(), @path)

    type_nip(view, @unknown_nip)

    assert notice_kind(view, "alert") == "error"
    assert has_element?(view, "#company-name")
    assert has_element?(view, "#nip-form button[type=submit][disabled]")

    view
    |> form("#nip-form", %{
      company_name: "Pracownia Nowak",
      address: "ul. Ogrodowa 5, Kraków",
      email: "jan@example.com"
    })
    |> render_submit()

    assert [
             %{
               nip: @unknown_nip,
               name: "Pracownia Nowak",
               registry_snapshot: nil,
               last_step: :company
             }
           ] = drafts()
  end

  test "a register that does not answer leaves the fields to fill in by hand" do
    Req.Test.stub(:nip_api, &Plug.Conn.send_resp(&1, 500, ""))
    {:ok, view, _html} = live(build_conn(), @path)

    type_nip(view, @found_nip)

    assert notice_kind(view, "status") == "info"
    assert has_element?(view, "#company-name")
    assert has_element?(view, "#company-address")
  end

  test "a company that already exists in Firmowid goes through the step like any other" do
    AccountsFixtures.admin_fixture()
    [organization | _others] = Core.list_organizations!(authorize?: false)
    {:ok, view, _html} = live(build_conn(), @path)

    type_nip(view, organization.nip)

    # Nothing says the company has an account: the step goes on as for a company found in the register.
    refute has_element?(view, "#nip-status [data-kind=notice]")
    refute has_element?(view, ~s(#nip-form a[href="/rejestracja/zespol"]))
    assert has_element?(view, "#email")

    view
    |> form("#nip-form", %{
      company_name: "Acme Sp. z o.o.",
      address: "ul. Przykładowa 1, Warszawa",
      email: "biuro@example.com"
    })
    |> render_change()

    view |> element("#nip-form") |> render_submit()
    assert [draft] = drafts()
    assert draft.nip == organization.nip
  end

  test "an address that already has an account blocks the step, on the screen and on the server" do
    taken = to_string(AccountsFixtures.admin_fixture().email)
    {:ok, view, _html} = live(build_conn(), @path)
    type_nip(view, @found_nip)

    view |> form("#nip-form", %{email: "nikt@example.com"}) |> render_change()
    refute has_element?(view, "#email-account-notice")
    refute has_element?(view, "#nip-form button[type=submit][disabled]")

    view |> form("#nip-form", %{email: taken}) |> render_change()
    assert has_element?(view, "#email-account-notice")
    assert has_element?(view, ~s(#email-account-notice a[href="/zaloguj"]))
    assert has_element?(view, "#nip-form button[type=submit][disabled]")

    # The server refuses on its own, whatever the screen shows.
    view |> element("#nip-form") |> render_submit(%{email: taken})
    assert drafts() == []

    view |> form("#nip-form", %{email: "nikt@example.com"}) |> render_change()
    refute has_element?(view, "#email-account-notice")
    view |> element("#nip-form") |> render_submit()
    assert [%{nip: @found_nip}] = drafts()
  end

  test "over the limit of the check before saving, the step is refused whatever the address" do
    {:ok, view, _html} = live(build_conn(), @path)
    type_nip(view, @found_nip)

    for _hit <- 1..20,
        do: CompanyLookupRateLimiter.hit("email_account_save:127.0.0.1", to_timeout(hour: 1), 20)

    view |> form("#nip-form", %{email: "nikt@example.com"}) |> render_change()
    view |> element("#nip-form") |> render_submit()

    assert has_element?(view, "#email-error")
    refute has_element?(view, "#email-account-notice")
    assert drafts() == []
  end

  test "what the visitor corrects after Edit goes into the draft, next to the register's snapshot" do
    {:ok, view, _html} = live(build_conn(), @path)

    type_nip(view, @found_nip)
    assert notice_kind(view, "status") == "success"

    view |> element("[data-part=action]") |> render_click()

    view
    |> form("#nip-form", %{company_name: "Acme Polska Sp. z o.o.", email: "biuro@example.com"})
    |> render_change()

    assert render(view) =~ "Acme Polska"

    view |> element("#nip-form") |> render_submit()

    assert [draft] = drafts()
    assert draft.name == "Acme Polska Sp. z o.o."
    assert draft.legal_form == :limited_company
    assert draft.is_vat_payer
    assert draft.registry_snapshot["name"] == "Acme Sp. z o.o."
    assert to_string(draft.email) == "biuro@example.com"
  end

  test "a changed NIP drops the company of the earlier one with its stamps and later answers, and keeps the e-mail" do
    {conn, token} = visitor()
    {:ok, view, _html} = live(conn, @path)
    type_nip(view, @found_nip)
    view |> form("#nip-form", %{email: "biuro@example.com"}) |> render_submit()

    # The visitor went on: industry answered, the bank skipped.
    {:ok, draft} = Core.get_onboarding_draft(token)

    Ash.Seed.update!(draft, %{
      industry: :services,
      bills_hourly: true,
      bank_state: :skipped,
      last_step: :bank
    })

    {:ok, view, html} = live(recycle(conn), @path)
    assert html =~ "stamp-"

    html = type_nip(view, @unknown_nip)
    refute html =~ "Acme"
    refute html =~ "stamp-"

    view
    |> form("#nip-form", %{company_name: "Nowak", address: "ul. Przykładowa 1, Kraków"})
    |> render_submit()

    assert {:ok, saved} = Core.get_onboarding_draft(token)
    assert saved.nip == @unknown_nip
    assert is_nil(saved.industry) and is_nil(saved.bills_hourly)
    assert saved.bank_state == :none and saved.last_step == :company
    assert to_string(saved.email) == "biuro@example.com"
  end

  test "the full form of a limited company is written as its abbreviation, in the draft and in the company" do
    {conn, token} = visitor()
    {:ok, view, _html} = live(conn, @path)
    type_nip(view, @unknown_nip)

    view
    |> form("#nip-form", %{
      company_name: "ACME SPÓŁKA Z OGRANICZONĄ ODPOWIEDZIALNOŚCIĄ",
      address: "ul. Przykładowa 1, Kraków",
      email: "biuro@example.com"
    })
    |> render_submit()

    assert {:ok, draft} = Core.get_onboarding_draft(token)
    assert draft.name == "ACME sp. z o.o."
    assert draft.legal_form == :limited_company

    user = AccountsFixtures.user_fixture()
    Ash.Seed.update!(draft, %{industry: :services, last_step: :plan})

    assert {:ok, %{organization: organization}} =
             Core.finalize_onboarding_draft(draft.id, user, actor: user)

    assert organization.name == "ACME sp. z o.o."
    assert organization.display_name == "Acme"
    assert organization.legal_form == :limited_company
  end

  test "the e-mail address is required and must look like one" do
    {:ok, view, _html} = live(build_conn(), @path)
    type_nip(view, @found_nip)

    view |> element("#nip-form") |> render_submit()
    assert has_element?(view, "#email-error")

    view |> form("#nip-form", %{email: "nie-adres"}) |> render_submit()
    assert has_element?(view, "#email-error")
    assert drafts() == []
  end

  test "the activity of the register reaches the draft and the card of the later steps" do
    conn = get(build_conn(), @path)
    {:ok, view, _html} = live(conn)
    type_nip(view, @found_nip)
    view |> form("#nip-form", %{email: "biuro@example.com"}) |> render_submit()
    assert_patch(view, "/rejestracja/branza")

    assert [%{registry_snapshot: %{"activity" => "62.01.Z Programowanie"}}] = drafts()

    {:ok, _industry, html} = live(recycle(conn), "/rejestracja/branza")
    assert html =~ "62.01.Z Programowanie"
  end

  test "a refresh brings the saved answers back" do
    conn = get(build_conn(), @path)
    {:ok, view, _html} = live(conn)
    type_nip(view, @found_nip)
    view |> form("#nip-form", %{email: "biuro@example.com"}) |> render_submit()

    {:ok, view, _html} = live(recycle(conn), @path)

    assert has_element?(view, ~s(#nip[value="999 179 20 98"]))
    assert has_element?(view, ~s(#email[value="biuro@example.com"]))
    assert notice_kind(view, "status") == "success"
  end

  test "going back to the start keeps the answers" do
    conn = get(build_conn(), @path)
    {:ok, view, _html} = live(conn)
    type_nip(view, @found_nip)
    view |> form("#nip-form", %{email: "biuro@example.com"}) |> render_submit()
    assert_patch(view, "/rejestracja/branza")

    {:ok, view, _html} = live(recycle(conn), @path)

    # The steps are one LiveView: going back patches to the start, and the card stays.
    view |> element("#nip-back") |> render_click()
    assert_patch(view, "/rejestracja")
    assert has_element?(view, "#start-company")
    assert has_element?(view, "#company-card")

    {:ok, view, _html} = live(recycle(conn), @path)
    assert has_element?(view, ~s(#nip[value="999 179 20 98"]))
  end

  test "another visitor does not see someone else's draft" do
    conn = get(build_conn(), @path)
    {:ok, view, _html} = live(conn)
    type_nip(view, @found_nip)
    view |> form("#nip-form", %{email: "biuro@example.com"}) |> render_submit()

    {:ok, other, _html} = live(build_conn(), @path)

    refute has_element?(other, ~s(#nip[value="999 179 20 98"]))
    refute has_element?(other, ~s(#email[value="biuro@example.com"]))
  end
end
