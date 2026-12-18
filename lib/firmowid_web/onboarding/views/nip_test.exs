defmodule FirmowidWeb.Onboarding.Views.NipTest do
  use FirmowidWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Firmowid.AccountsFixtures
  alias Firmowid.Core
  alias Firmowid.Core.Services.CompanyLookupRateLimiter
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias FirmowidWeb.Onboarding.Utilities.CardData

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

    assert_patch(view, "/rejestracja/branza")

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

  test "an address that already has an account keeps what was typed and leads to the login" do
    taken = to_string(AccountsFixtures.admin_fixture().email)
    {:ok, view, _html} = live(build_conn(), @path)
    type_nip(view, @found_nip)

    view |> form("#nip-form", %{email: taken}) |> render_change()
    assert has_element?(view, "#email-account-notice")
    refute has_element?(view, "#nip-form button[type=submit][disabled]")

    assert {:error, {:live_redirect, %{to: "/rejestracja/logowanie?z=branza"}}} =
             view |> element("#nip-form") |> render_submit()

    assert [%{nip: @found_nip, last_step: :company} = draft] = drafts()
    assert to_string(draft.email) == taken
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
    assert draft.name == "Acme Polska sp. z o.o."
    assert draft.legal_form == :limited_company
    assert draft.is_vat_payer
    assert draft.registry_snapshot["name"] == "Acme sp. z o.o."
    assert to_string(draft.email) == "biuro@example.com"
  end

  test "a changed NIP drops the company of the earlier one with its stamps and later answers, and keeps the e-mail" do
    {conn, token} = visitor()
    {:ok, view, _html} = live(conn, @path)
    type_nip(view, @found_nip)
    view |> form("#nip-form", %{email: "biuro@example.com"}) |> render_submit()

    # The visitor went on: industry answered, KSeF connected, the bank skipped.
    {:ok, draft} = Core.get_onboarding_draft(token)

    Ash.Seed.update!(draft, %{
      industry: :services,
      bills_hourly: true,
      ksef_state: :connected,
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
    assert saved.ksef_state == :none
    assert to_string(saved.email) == "biuro@example.com"

    # The industry step is to be taken again: the later steps send the visitor back to it.
    for path <- ~w(/rejestracja/ksef /rejestracja/bank /rejestracja/plan) do
      assert {:error, {:live_redirect, %{to: "/rejestracja/branza"}}} = live(recycle(conn), path)
    end
  end

  test "a signed-in account founds the company with its own address, which the step does not let change" do
    user = AccountsFixtures.user_fixture()
    conn = get(log_in_user(build_conn(), user), @path)
    token = get_session(conn, "onboarding_draft_token")
    {:ok, view, _html} = live(recycle(conn), @path)

    refute has_element?(view, "#email")
    assert has_element?(view, ~s(#account-email[disabled][value="#{user.email}"]))

    type_nip(view, @unknown_nip)

    view
    |> form("#nip-form", %{company_name: "Pracownia Nowak", address: "ul. Ogrodowa 5, Kraków"})
    |> render_submit()

    assert_patch(view, "/rejestracja/branza")
    assert {:ok, draft} = Core.get_onboarding_draft(token)
    assert to_string(draft.email) == to_string(user.email)
    assert draft.user_id == user.id
  end

  test "re-submitting the same NIP does not lose the VAT answer of the industry step" do
    {conn, token} = visitor()
    {:ok, view, _html} = live(conn, @path)
    type_nip(view, @unknown_nip)

    view
    |> form("#nip-form", %{
      company_name: "Pracownia Nowak",
      address: "ul. Ogrodowa 5, Kraków",
      email: "biuro@example.com"
    })
    |> render_submit()

    # The visitor went on and answered the industry step as a company exempt from VAT.
    {:ok, draft} = Core.get_onboarding_draft(token)

    Ash.Seed.update!(draft, %{
      industry: :gastronomy,
      bills_hourly: false,
      is_vat_payer: false,
      vat_exemption_type: :art_113,
      last_step: :industry
    })

    # Coming back and pressing "This is my company" again, with nothing changed.
    {:ok, view, _html} = live(recycle(conn), @path)
    view |> element("#nip-form") |> render_submit()
    assert_patch(view, "/rejestracja/branza", 2_000)

    assert has_element?(view, "#industry-gastronomy.border-teal-400")
    assert has_element?(view, "#vat button[phx-value-choice=exempt][aria-pressed=true]")

    assert {:ok, saved} = Core.get_onboarding_draft(token)
    assert saved.industry == :gastronomy
    assert saved.bills_hourly == false
    refute saved.is_vat_payer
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
    # The name in the app was left blank, so the full name stands, as in the old sign-up.
    assert organization.display_name == "ACME sp. z o.o."
    assert organization.legal_form == :limited_company
  end

  test "the abbreviation a visitor typed is written as the full form is, in any case and with or without dots" do
    for typed <- [
          "Acme Sp. z o.o.",
          "Acme SP. Z O.O.",
          "Acme sp z oo",
          "Acme Sp. z o.o",
          "Acme sp. z o. o."
        ] do
      assert CardData.abbreviate_form(typed) == "Acme sp. z o.o.", typed
    end

    # A word that only starts like it stays as it is.
    assert CardData.abbreviate_form("Spzoz") == "Spzoz"
  end

  test "the name in the app starts as the company's name without its form, and what the visitor writes reaches the company" do
    {conn, token} = visitor()
    {:ok, view, _html} = live(conn, @path)
    type_nip(view, @found_nip)

    assert has_element?(view, ~s(#company-display-name[value="Acme"]))
    assert render(view) =~ "Na fakturach zostaje pełna nazwa z rejestru."

    view
    |> form("#nip-form", %{display_name: "Acme Polska", email: "biuro@example.com"})
    |> render_submit()

    assert {:ok, draft} = Core.get_onboarding_draft(token)
    assert draft.display_name == "Acme Polska"

    user = AccountsFixtures.user_fixture()
    Ash.Seed.update!(draft, %{industry: :services, last_step: :plan})

    assert {:ok, %{organization: organization}} =
             Core.finalize_onboarding_draft(draft.id, user, actor: user)

    assert organization.display_name == "Acme Polska"
    assert organization.name == "Acme sp. z o.o."
  end

  test "a name the register gives with a capital S is shown and saved as sp. z o.o. everywhere" do
    {conn, token} = visitor()
    {:ok, view, _html} = live(conn, @path)
    html = type_nip(view, @found_nip)

    # The register said "Acme Sp. z o.o."; the notice, the card and the field show the abbreviation.
    assert html =~ "Acme sp. z o.o."
    refute html =~ "Sp. z o.o."

    view |> form("#nip-form", %{email: "biuro@example.com"}) |> render_submit()
    assert {:ok, draft} = Core.get_onboarding_draft(token)
    assert draft.name == "Acme sp. z o.o."
    assert draft.registry_snapshot["name"] == "Acme sp. z o.o."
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
