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

  # The steps follow the account: whoever opens them is logged in already.
  defp visitor_conn, do: log_in_user(build_conn(), AccountsFixtures.user_without_company_fixture())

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
    conn = get(visitor_conn(), @path)
    {recycle(conn), get_session(conn, "onboarding_draft_token")}
  end

  test "a NIP with a wrong check digit is an error and the step cannot be passed" do
    {:ok, view, _html} = live(visitor_conn(), @path)

    type_nip(view, "9991792099")

    assert notice_kind(view, "alert") == "error"
    assert has_element?(view, "#nip-form button[type=submit][disabled]")

    view |> element("#nip-form") |> render_submit()
    assert drafts() == []
  end

  test "a NIP the registers do not know leaves the fields to fill in by hand, with VAT as an active payer" do
    {:ok, view, _html} = live(visitor_conn(), @path)

    type_nip(view, @unknown_nip)

    assert notice_kind(view, "alert") == "error"
    assert has_element?(view, "#company-name")
    assert has_element?(view, ~s(#vat button[phx-value-choice="payer"][aria-pressed="true"]))
    assert has_element?(view, "#nip-form button[type=submit][disabled]")

    view
    |> form("#nip-form", %{company_name: "Pracownia Nowak", address: "ul. Ogrodowa 5, Kraków"})
    |> render_submit()

    assert_patch(view, "/rejestracja/ksef")

    assert [
             %{
               nip: @unknown_nip,
               name: "Pracownia Nowak",
               registry_snapshot: nil,
               is_vat_payer: true,
               last_step: :company
             }
           ] = drafts()
  end

  test "a register that does not answer leaves the fields to fill in by hand" do
    Req.Test.stub(:nip_api, &Plug.Conn.send_resp(&1, 500, ""))
    {:ok, view, _html} = live(visitor_conn(), @path)

    type_nip(view, @found_nip)

    assert notice_kind(view, "status") == "info"
    assert has_element?(view, "#company-name")
    assert has_element?(view, "#company-address")
    assert has_element?(view, "#company-display-name")
    assert has_element?(view, "#vat")
  end

  test "a company that already exists in Firmowid goes through the step like any other" do
    AccountsFixtures.admin_fixture()
    [organization | _others] = Core.list_organizations!(authorize?: false)
    {:ok, view, _html} = live(visitor_conn(), @path)

    type_nip(view, organization.nip)

    # Nothing says the company has an account: the step goes on as for a company found in the register.
    refute has_element?(view, "#nip-status [data-kind=notice]")
    refute has_element?(view, ~s(#nip-form a[href="/rejestracja/zespol"]))

    view
    |> form("#nip-form", %{
      company_name: "Acme Sp. z o.o.",
      address: "ul. Przykładowa 1, Warszawa"
    })
    |> render_change()

    view |> element("#nip-form") |> render_submit()
    assert [draft] = drafts()
    assert draft.nip == organization.nip
  end

  test "what the visitor corrects after Edit goes into the draft, next to the register's snapshot" do
    {:ok, view, _html} = live(visitor_conn(), @path)

    type_nip(view, @found_nip)
    assert notice_kind(view, "status") == "success"

    view |> element("[data-part=action]") |> render_click()

    view |> form("#nip-form", %{company_name: "Acme Polska Sp. z o.o."}) |> render_change()

    assert render(view) =~ "Acme Polska"

    view |> element("#nip-form") |> render_submit()

    assert [draft] = drafts()
    assert draft.name == "Acme Polska sp. z o.o."
    assert draft.legal_form == :limited_company
    assert draft.is_vat_payer
    assert draft.registry_snapshot["name"] == "Acme sp. z o.o."
  end

  test "a changed NIP drops the company of the earlier one with its stamps and later answers" do
    {conn, token} = visitor()
    {:ok, view, _html} = live(conn, @path)
    type_nip(view, @found_nip)
    view |> element("#nip-form") |> render_submit()

    # The visitor went on: KSeF connected, the bank skipped.
    {:ok, draft} = Core.get_onboarding_draft(token)

    Ash.Seed.update!(draft, %{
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
    assert saved.bank_state == :none and saved.last_step == :company
    assert saved.ksef_state == :none

    # KSeF is to be taken again: the steps after it send the visitor back to it.
    for path <- ~w(/rejestracja/bank /rejestracja/plan) do
      assert {:error, {:live_redirect, %{to: "/rejestracja/ksef"}}} = live(recycle(conn), path)
    end
  end

  test "a signed-in account has no e-mail field, and the draft it starts is its own" do
    user = AccountsFixtures.user_without_company_fixture()
    conn = get(log_in_user(build_conn(), user), @path)
    token = get_session(conn, "onboarding_draft_token")
    {:ok, view, _html} = live(recycle(conn), @path)

    refute has_element?(view, "#email")
    refute has_element?(view, "#account-email")

    type_nip(view, @unknown_nip)

    view
    |> form("#nip-form", %{company_name: "Pracownia Nowak", address: "ul. Ogrodowa 5, Kraków"})
    |> render_submit()

    assert_patch(view, "/rejestracja/ksef")
    assert {:ok, draft} = Core.get_onboarding_draft(token)
    assert draft.user_id == user.id
  end

  test "VAT starts from what the register said, and the answer is saved and comes back after a refresh" do
    {conn, token} = visitor()
    {:ok, view, _html} = live(conn, @path)
    type_nip(view, @found_nip)

    assert has_element?(view, ~s(#vat button[phx-value-choice="payer"][aria-pressed="true"]))
    assert has_element?(view, "#company-card", "Czynny podatnik VAT")

    view |> element("#vat button[phx-value-choice=exempt]") |> render_click()
    assert has_element?(view, "#company-card", "Zwolniony z VAT")
    view |> element("#nip-form") |> render_submit()
    assert_patch(view, "/rejestracja/ksef")

    assert {:ok, %{is_vat_payer: false, vat_exemption_type: :art_113}} =
             Core.get_onboarding_draft(token)

    # Back on the step the answer is the visitor's, not the register's, and pressing the button again keeps it.
    {:ok, view, _html} = live(recycle(conn), @path)
    assert has_element?(view, ~s(#vat button[phx-value-choice="exempt"][aria-pressed="true"]))
    assert has_element?(view, ~s(#vat-exemption-type option[value="art_113"][selected]))

    view |> element("#nip-form") |> render_submit()
    assert_patch(view, "/rejestracja/ksef")
    assert {:ok, %{is_vat_payer: false}} = Core.get_onboarding_draft(token)
  end

  test "a company exempt from VAT says the kind of exemption, and the legal basis of the other kind is required" do
    {conn, token} = visitor()
    {:ok, view, _html} = live(conn, @path)
    type_nip(view, @found_nip)

    refute has_element?(view, "#vat-exemption-type")
    view |> element("#vat button[phx-value-choice=exempt]") |> render_click()
    assert has_element?(view, "#vat-exemption-type")
    refute has_element?(view, "#vat-exemption-basis")

    view |> form("#nip-form", %{vat_exemption_type: "other"}) |> render_change()
    assert has_element?(view, "#vat-exemption-basis")

    # Without the basis nothing is saved.
    view |> element("#nip-form") |> render_submit()
    assert has_element?(view, "#vat-exemption-basis-error")
    assert_push_event(view, "onboarding:show-error", %{})
    assert {:ok, nil} = Core.get_onboarding_draft(token)

    # Spaces alone are no basis either.
    view
    |> form("#nip-form", %{vat_exemption_type: "other", vat_exemption_basis: "   "})
    |> render_change()

    view |> element("#nip-form") |> render_submit()
    assert has_element?(view, "#vat-exemption-basis-error")
    assert {:ok, nil} = Core.get_onboarding_draft(token)

    view
    |> form("#nip-form", %{
      vat_exemption_type: "other",
      vat_exemption_basis: "Art. 43 ust. 1 pkt 19"
    })
    |> render_change()

    view |> element("#nip-form") |> render_submit()
    assert_patch(view, "/rejestracja/ksef")

    assert {:ok,
            %{
              is_vat_payer: false,
              vat_exemption_type: :other,
              vat_exemption_basis: "Art. 43 ust. 1 pkt 19"
            }} = Core.get_onboarding_draft(token)

    # What was saved comes back after a reload.
    {:ok, view, _html} = live(recycle(conn), @path)
    assert has_element?(view, ~s(#vat-exemption-type option[value="other"][selected]))
    assert has_element?(view, ~s(#vat-exemption-basis[value="Art. 43 ust. 1 pkt 19"]))
  end

  test "the full form of a limited company is written as its abbreviation, in the draft and in the company" do
    {conn, token} = visitor()
    {:ok, view, _html} = live(conn, @path)
    type_nip(view, @unknown_nip)

    view
    |> form("#nip-form", %{
      company_name: "ACME SPÓŁKA Z OGRANICZONĄ ODPOWIEDZIALNOŚCIĄ",
      address: "ul. Przykładowa 1, Kraków"
    })
    |> render_submit()

    assert {:ok, draft} = Core.get_onboarding_draft(token)
    assert draft.name == "ACME sp. z o.o."
    assert draft.legal_form == :limited_company

    # The draft is the logged-in account's, which founds the company.
    user = Core.get_user!(draft.user_id, authorize?: false)
    Ash.Seed.update!(draft, %{last_step: :plan})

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

    view |> form("#nip-form", %{display_name: "Acme Polska"}) |> render_submit()

    assert {:ok, draft} = Core.get_onboarding_draft(token)
    assert draft.display_name == "Acme Polska"

    # The draft is the logged-in account's, which founds the company.
    user = Core.get_user!(draft.user_id, authorize?: false)
    Ash.Seed.update!(draft, %{last_step: :plan})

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

    view |> element("#nip-form") |> render_submit()
    assert {:ok, draft} = Core.get_onboarding_draft(token)
    assert draft.name == "Acme sp. z o.o."
    assert draft.registry_snapshot["name"] == "Acme sp. z o.o."
  end

  test "the activity of the register reaches the draft" do
    conn = get(visitor_conn(), @path)
    {:ok, view, _html} = live(conn)
    type_nip(view, @found_nip)
    view |> element("#nip-form") |> render_submit()
    assert_patch(view, "/rejestracja/ksef")

    assert [%{registry_snapshot: %{"activity" => "62.01.Z Programowanie"}}] = drafts()
  end

  test "a refresh brings the saved answers back" do
    conn = get(visitor_conn(), @path)
    {:ok, view, _html} = live(conn)
    type_nip(view, @found_nip)
    view |> element("#nip-form") |> render_submit()

    {:ok, view, _html} = live(recycle(conn), @path)

    assert has_element?(view, ~s(#nip[value="999 179 20 98"]))
    assert notice_kind(view, "status") == "success"
  end

  test "going back to the start keeps the answers" do
    conn = get(visitor_conn(), @path)
    {:ok, view, _html} = live(conn)
    type_nip(view, @found_nip)
    view |> element("#nip-form") |> render_submit()
    assert_patch(view, "/rejestracja/ksef")

    {:ok, view, _html} = live(recycle(conn), @path)

    # The steps are one LiveView: going back patches to the start, and the card stays.
    view |> element("#nip-back") |> render_click()
    assert_patch(view, "/rejestracja/start")
    assert has_element?(view, "#start-company")
    assert has_element?(view, "#company-card")

    {:ok, view, _html} = live(recycle(conn), @path)
    assert has_element?(view, ~s(#nip[value="999 179 20 98"]))
  end

  test "another visitor does not see someone else's draft" do
    conn = get(visitor_conn(), @path)
    {:ok, view, _html} = live(conn)
    type_nip(view, @found_nip)
    view |> element("#nip-form") |> render_submit()

    {:ok, other, _html} = live(visitor_conn(), @path)

    refute has_element?(other, ~s(#nip[value="999 179 20 98"]))
  end
end
