defmodule FirmowidWeb.Onboarding.Views.LoginTest do
  @moduledoc "The end of the sign-up flow: the code, the account and the company it founds."

  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  alias Firmowid.Core
  alias Firmowid.Core.Services.CompanyLookupRateLimiter
  alias Firmowid.OnboardingFixtures
  alias Firmowid.Test.Support.AuthEmailHelpers
  alias FirmowidWeb.Onboarding.Utilities.LoginIntent
  alias FirmowidWeb.Onboarding.Utilities.SignInLink

  @moduletag capture_log: true
  @link_salt "onboarding sign-in link"

  setup :set_swoosh_global

  setup do
    # The visitors of the tests share one address, and its limit.
    :ets.delete_all_objects(CompanyLookupRateLimiter)
    :ok
  end

  # A visitor who has opened the flow once, so the cookie with their draft's token is in the connection.
  defp visitor(conn \\ build_conn()) do
    conn = get(conn, "/rejestracja")
    {recycle(conn), get_session(conn, "onboarding_draft_token")}
  end

  defp finished_draft(token, attrs \\ %{}) do
    OnboardingFixtures.onboarding_draft!(
      Map.merge(
        %{
          token: token,
          nip: unique_nip(),
          name: "Acme Sp. z o.o.",
          address: "ul. Przykładowa 1, Warszawa",
          legal_form: :limited_company,
          is_vat_payer: true,
          email: unique_email(),
          industry: :services,
          bills_hourly: true,
          last_step: :plan
        },
        attrs
      )
    )
  end

  # The code's limit counts per address across the whole run, so every visitor has an address of their own.
  defp unique_email, do: "jan#{System.unique_integer([:positive])}@acme.pl"

  # The visitor asks for the code on the login screen, and the mail is read as the mailbox owner would:
  # the button of the mail carries the code, which is what the visitor would type.
  defp mailed_code(conn, login \\ "/rejestracja/zaloguj", sent \\ "/rejestracja/sprawdz-skrzynke") do
    AuthEmailHelpers.drain_sent_emails()
    {:ok, view, _html} = live(conn, login)
    view |> element("#send-link") |> render_click()
    assert_patch(view, sent)
    received_code()
  end

  defp received_code do
    assert_email_sent(fn email -> send(self(), {:mail, email}) end)
    assert_received {:mail, %{text_body: body}}
    [link_token] = Regex.run(~r{/rejestracja/wejdz/(\S+)}, body, capture: :all_but_first)
    {:ok, %{"code" => code}} = SignInLink.verify(link_token)
    {code, link_token}
  end

  # The visitor types the code on the screen of the code, in the browser that holds the draft.
  defp enter_code(conn, code, sent \\ "/rejestracja/sprawdz-skrzynke") do
    {:ok, view, html} = live(conn, sent)
    [email] = Regex.run(~r/name="user\[email\]" value="([^"]+)"/, html, capture: :all_but_first)

    view
    |> form("#code-form", %{"user" => %{"email" => email, "otp" => code}})
    |> submit_form(conn)
  end

  # What a browser posts when the binding it was given is for the draft, whoever the visitor is.
  defp post_code(conn, draft, code) do
    post(conn, ~p"/auth/user/otp/sign_in", %{
      "user" => %{"email" => to_string(draft.email), "otp" => code},
      "onboarding_link" => SignInLink.token(to_string(draft.email), draft.id)
    })
  end

  defp organizations_with(nip), do: Enum.filter(Core.list_organizations!(authorize?: false), &(&1.nip == nip))

  defp draft_gone?(token), do: match?({:ok, nil}, Core.get_onboarding_draft(token))

  # The toast a login of the flow leaves for the page it lands on.
  defp error_toast(conn), do: Phoenix.Flash.get(conn.assigns.flash, :error)

  defp registration_text(msgid),
    do:
      Gettext.with_locale(Firmowid.Gettext, "pl", fn ->
        Gettext.dpgettext(Firmowid.Gettext, "default", "registration", msgid, %{})
      end)

  test "a new person logs in with the code and has their company, as its owner, and no draft" do
    {conn, token} = visitor()
    draft = finished_draft(token)

    {code, _link} = mailed_code(conn)
    conn = enter_code(recycle(conn), code)

    assert [organization] = organizations_with(draft.nip)
    assert redirected_to(conn) == "/rejestracja/gotowe?firma=#{organization.id}"
    assert organization.name == "Acme Sp. z o.o."
    assert organization.legal_form == :limited_company
    assert organization.industry == :services

    owner = Core.get_user!(organization.owner_id, authorize?: false)
    assert to_string(owner.email) == to_string(draft.email)
    assert draft_gone?(token)

    {:ok, _view, html} = live(recycle(conn), redirected_to(conn))
    assert html =~ "Acme"
  end

  test "a company of the sign-up flow has its onboarding finished at once, and its owner goes into the app, not to the first steps" do
    {conn, token} = visitor()
    draft = finished_draft(token)
    {code, _link} = mailed_code(conn)
    conn = enter_code(recycle(conn), code)
    assert [organization] = organizations_with(draft.nip)
    assert Core.get_organization!(organization.id, authorize?: false).onboarding_completed_at

    # The last screen only asks where they heard of Firmowid, and the switch of companies leads into the app.
    {:ok, view, _html} = live(recycle(conn), redirected_to(conn))
    view |> element("#ready-form") |> render_submit()

    switched = post(recycle(conn), ~p"/organizacja/przelacz", %{"organizacja" => organization.id})

    # Where an ordinary login leads an owner.
    assert {:error, {:live_redirect, %{to: inbox}}} =
             live(recycle(switched), redirected_to(switched))

    assert inbox == ~p"/skrzynka"
    assert {:ok, _inbox, _html} = live(recycle(switched), ~p"/skrzynka")
  end

  test "the last screen says what is connected: almost ready with a hint, ready once KSeF and the bank are done" do
    {conn, token} = visitor()
    draft = finished_draft(token)
    {code, _link} = mailed_code(conn)
    conn = enter_code(recycle(conn), code)
    assert [organization] = organizations_with(draft.nip)

    {:ok, view, _html} = live(recycle(conn), redirected_to(conn))
    assert has_element?(view, "h1", "Firma jest prawie gotowa.")
    assert render(view) =~ "KSeF i bank połączysz w każdej chwili w ustawieniach."

    Firmowid.InvoicingFixtures.connect_ksef!(organization.id)
    Firmowid.FinancesFixtures.bank_account_fixture_for_organization!(organization.id)

    {:ok, view, _html} = live(recycle(conn), redirected_to(conn))
    assert has_element?(view, "h1", "Firma jest gotowa.")
    assert render(view) =~ "Karta ma wszystkie pieczątki."
    refute render(view) =~ "Pominięty krok"
  end

  test "the last screen of a company whose KSeF is still connecting says so, and does not send them to the settings for it" do
    {conn, token} = visitor()
    draft = finished_draft(token)
    Ash.Seed.update!(draft, %{ksef_state: :connecting})
    {code, _link} = mailed_code(conn)
    conn = enter_code(recycle(conn), code)

    {:ok, view, html} = live(recycle(conn), redirected_to(conn))
    assert has_element?(view, "h1", "Firma jest prawie gotowa.")
    assert html =~ "KSeF łączy się w tle - pieczątka przybije się sama, kiedy faktury spłyną."
    refute html =~ "Przejdź do banku"
    assert html =~ "łączymy"
    refute html =~ "KSeF i bank połączysz"
    refute html =~ "KSeF połączysz"
    assert html =~ "Bank połączysz w każdej chwili w ustawieniach."
  end

  test "the welcome email of a company that finished its onboarding at founding is the one for nothing connected, with settings buttons" do
    {conn, token} = visitor()
    draft = finished_draft(token)
    {code, _link} = mailed_code(conn)
    enter_code(recycle(conn), code)
    assert [organization] = organizations_with(draft.nip)

    organization = Core.get_organization!(organization.id, authorize?: false)
    owner = Core.get_user!(organization.owner_id, authorize?: false)
    scope = Firmowid.Scope.new!(Core.load_member(owner, organization.id), organization.id)

    # Nothing connected, and the first steps are over: the buttons lead to the settings.
    assert {:ok, %{variant: :nothing_connected, first_steps?: false}} =
             Firmowid.Guidance.Emails.Welcome.content(%{organization: organization, scope: scope})
  end

  test "the button of the mail opens its screen in a browser that has no cookie of the flow" do
    {conn, token} = visitor()
    finished_draft(token)
    {_code, link_token} = mailed_code(conn)

    assert {:ok, view, _html} = live(build_conn(), "/rejestracja/wejdz/#{link_token}")
    assert has_element?(view, "#code-form")
  end

  test "a wrong code sent from the button of the mail in another browser goes to the screen that offers a new one" do
    {conn, token} = visitor()
    draft = finished_draft(token)
    {_code, link_token} = mailed_code(conn)

    wrong =
      post(build_conn(), ~p"/auth/user/otp/sign_in", %{
        "user" => %{"email" => to_string(draft.email), "otp" => "IIIIII"},
        "onboarding_link" => link_token
      })

    assert redirected_to(wrong) == "/rejestracja/link-wygasl/#{link_token}"
  end

  test "logging in without the company founds nothing and ties the draft to no account" do
    existing = admin_fixture()
    {conn, token} = visitor()
    draft = finished_draft(token, %{email: to_string(existing.email)})
    {code, _link} = mailed_code(conn)

    # The visitor chose Google from the steps (which marks the session), then turned back.
    conn = post(recycle(conn), ~p"/rejestracja/logowanie/google?z=nip")
    assert LoginIntent.fetch(conn)

    conn = post(recycle(conn), ~p"/rejestracja/logowanie/bez-firmy")
    assert redirected_to(conn) == "/zaloguj"
    refute LoginIntent.fetch(conn)

    # The ordinary sign-in with the code: no binding, no mark.
    conn =
      post(recycle(conn), ~p"/auth/user/otp/sign_in", %{
        "user" => %{"email" => to_string(existing.email), "otp" => code}
      })

    assert organizations_with(draft.nip) == []
    assert {:ok, %{user_id: nil}} = Core.get_onboarding_draft(token)
    refute redirected_to(conn) =~ "/rejestracja"
  end

  test "the wordmark of the flow leads to the home page" do
    {conn, token} = visitor()
    finished_draft(token)

    {:ok, view, _html} = live(conn, "/rejestracja/zaloguj")
    assert has_element?(view, ~s(a#onboarding-home[href="/"][aria-label]))
  end

  test "someone with an account gets the company as another one and keeps the others" do
    existing = admin_fixture()
    before = Core.list_active_members(existing)
    assert [_one] = before

    {conn, token} = visitor()
    draft = finished_draft(token, %{email: to_string(existing.email)})
    {code, _link} = mailed_code(conn)
    conn = enter_code(recycle(conn), code)

    assert [organization] = organizations_with(draft.nip)
    assert redirected_to(conn) =~ organization.id
    assert length(Core.list_active_members(existing)) == 2

    assert Enum.all?(before, fn member ->
             Enum.any?(Core.list_active_members(existing), &(&1.id == member.id))
           end)
  end

  test "a wrong code is told on the screen of the code, founds nothing and leaves the draft" do
    {conn, token} = visitor()
    draft = finished_draft(token)
    {_code, _link} = mailed_code(conn)

    conn = enter_code(recycle(conn), "IIIIII")

    assert redirected_to(conn) == "/rejestracja/sprawdz-skrzynke?blad=kod"
    assert organizations_with(draft.nip) == []
    refute draft_gone?(token)

    {:ok, view, _html} = live(recycle(conn), "/rejestracja/sprawdz-skrzynke?blad=kod")
    assert has_element?(view, "#code-notice[data-kind=error]")
    view |> element("#code-notice button") |> render_click()
    refute has_element?(view, "#code-notice")
  end

  test "a login begun in the middle of the steps keeps its screen of the code before the plan" do
    {conn, token} = visitor()
    finished_draft(token, %{last_step: :company})

    {:ok, view, _html} = live(conn, "/rejestracja/sprawdz-skrzynke?z=branza&blad=kod")
    assert has_element?(view, "#code-notice[data-kind=error]")
  end

  test "after five wrong attempts the code is not tried any more, even the right one" do
    {conn, token} = visitor()
    draft = finished_draft(token)
    {code, _link} = mailed_code(conn)

    for _attempt <- 1..5,
        do: assert(redirected_to(post_code(recycle(conn), draft, "IIIIII")) =~ "blad=kod")

    limited = post_code(recycle(conn), draft, code)

    assert redirected_to(limited) == "/rejestracja/sprawdz-skrzynke?blad=limit"
    assert organizations_with(draft.nip) == []
    refute draft_gone?(token)
  end

  test "a code used a second time founds no second company" do
    {conn, token} = visitor()
    draft = finished_draft(token)
    {code, _link} = mailed_code(conn)

    first = enter_code(recycle(conn), code)
    assert redirected_to(first) =~ "/rejestracja/gotowe"

    second = post_code(build_conn(), draft, code)

    # The draft is gone with the company, so the screen that needs it is not the place to tell it.
    assert redirected_to(second) =~ "/rejestracja/link-wygasl/"
    assert [_only_one] = organizations_with(draft.nip)
  end

  test "a code that came to an address the draft no longer has founds nothing" do
    {conn, token} = visitor()
    draft = finished_draft(token)
    {code, _link} = mailed_code(conn)
    old_email = to_string(draft.email)

    # The screen was drawn for the old address; the visitor changed it after the code went out.
    {:ok, view, _html} = live(conn, "/rejestracja/sprawdz-skrzynke")
    Core.update_onboarding_draft!(Core.get_onboarding_draft!(token), %{email: unique_email()})

    conn =
      view
      |> form("#code-form", %{"user" => %{"email" => old_email, "otp" => code}})
      |> submit_form(recycle(conn))

    assert organizations_with(draft.nip) == []
    refute redirected_to(conn) =~ "/rejestracja/gotowe"
    refute draft_gone?(token)
  end

  test "the screen of the code needs the browser that holds the draft; the button of the mail does not" do
    {conn, token} = visitor()
    draft = finished_draft(token)
    {code, link_token} = mailed_code(conn)

    # Typing the code is for the browser that began the steps.
    assert {:error, {:live_redirect, _}} = live(build_conn(), "/rejestracja/sprawdz-skrzynke")

    # The button of the mail opens the same screen anywhere, with the code in it.
    other_browser = build_conn()
    {:ok, view, _html} = live(other_browser, "/rejestracja/wejdz/#{link_token}")
    assert has_element?(view, "#code-form-input[value='#{code}']")

    conn = view |> form("#code-form") |> submit_form(other_browser)

    assert [organization] = organizations_with(draft.nip)
    assert redirected_to(conn) =~ organization.id
  end

  test "the button of a mail whose code is past its time leads to the screen that offers a new code" do
    {conn, token} = visitor()
    draft = finished_draft(token)

    old =
      Phoenix.Token.sign(
        FirmowidWeb.Core.Endpoint,
        @link_salt,
        %{"email" => to_string(draft.email), "code" => "ABCDEF", "draft_id" => draft.id},
        signed_at: System.system_time(:second) - 16 * 60
      )

    assert {:error, {:live_redirect, %{to: "/rejestracja/link-wygasl/" <> _}}} =
             live(conn, "/rejestracja/wejdz/#{old}")

    {:ok, view, html} = live(build_conn(), "/rejestracja/link-wygasl/#{old}")
    assert has_element?(view, "#send-link")
    assert html =~ to_string(draft.email)
    # The code was chosen: only that way, a new code, and the way back to the choice.
    assert has_element?(view, "#login-back")
    refute has_element?(view, "#google")
    refute has_element?(view, "#password")
    refute has_element?(view, "#code-form")
    refute draft_gone?(token)
  end

  test "another address given on the change screen is the one the link goes to" do
    {conn, token} = visitor()
    finished_draft(token)

    {:ok, view, _html} = live(conn, "/rejestracja/zmien-email")
    new_address = unique_email()
    view |> form("#email-form", %{email: new_address}) |> render_submit()
    assert_patch(view, "/rejestracja/sprawdz-skrzynke")

    assert_email_sent(to: [{"", new_address}])
    assert {:ok, %{email: email}} = Core.get_onboarding_draft(token)
    assert to_string(email) == new_address
  end

  test "an address that already has an account gets no code from the change screen" do
    {conn, token} = visitor()
    finished_draft(token)
    taken = to_string(admin_fixture().email)
    AuthEmailHelpers.drain_sent_emails()

    {:ok, view, _html} = live(conn, "/rejestracja/zmien-email")
    view |> form("#email-form", %{email: taken}) |> render_change()
    assert has_element?(view, "#email-account-notice")
    refute has_element?(view, "#send-link[disabled]")

    # The server sends no code on its own either, whatever the screen shows: it saves the address
    # on the draft and keeps the visitor in the flow, on the screen of the account that has it.
    view |> form("#email-form", %{email: taken}) |> render_submit()
    assert_redirect(view, "/rejestracja/konto-istnieje")
    refute_email_sent(to: [{"", taken}])
    assert {:ok, %{email: email}} = Core.get_onboarding_draft(token)
    assert to_string(email) == taken

    {:ok, view, _html} = live(recycle(conn), "/rejestracja/zmien-email")
    view |> form("#email-form", %{email: unique_email()}) |> render_change()
    refute has_element?(view, "#email-account-notice")
  end

  test "the change screen opened from a link of the mail checks the address too" do
    {_conn, token} = visitor()
    draft = finished_draft(token)
    taken = to_string(admin_fixture().email)
    link = SignInLink.token(to_string(draft.email), draft.id)

    {:ok, view, _html} = live(build_conn(), "/rejestracja/link-wygasl/#{link}")
    render_patch(view, "/rejestracja/zmien-email")
    view |> form("#email-form", %{email: taken}) |> render_change()

    assert has_element?(view, "#email-account-notice")
  end

  test "over the limit of the check before saving, the change screen refuses without saying anything of the address" do
    {conn, token} = visitor()
    draft = finished_draft(token)
    taken = to_string(admin_fixture().email)
    AuthEmailHelpers.drain_sent_emails()

    for _hit <- 1..20,
        do: CompanyLookupRateLimiter.hit("email_account_save:127.0.0.1", to_timeout(hour: 1), 20)

    {:ok, view, _html} = live(conn, "/rejestracja/zmien-email")
    view |> form("#email-form", %{email: taken}) |> render_submit()

    assert has_element?(view, "#email-error")
    refute has_element?(view, "#email-account-notice")
    refute_email_sent(to: [{"", taken}])
    assert {:ok, %{email: email}} = Core.get_onboarding_draft(token)
    assert to_string(email) == to_string(draft.email)
  end

  test "an address that is not one is refused" do
    {conn, token} = visitor()
    draft = finished_draft(token)

    {:ok, view, _html} = live(conn, "/rejestracja/zmien-email")
    view |> form("#email-form", %{email: "nie-adres"}) |> render_submit()

    assert has_element?(view, "#email-error")
    assert {:ok, %{email: email}} = Core.get_onboarding_draft(token)
    assert to_string(email) == to_string(draft.email)
  end

  test "someone signed in founds another company from the plan step, without the login steps" do
    user = admin_fixture()
    {conn, token} = visitor(log_in_user(build_conn(), user))
    draft = finished_draft(token)

    {:ok, view, _html} = live(conn, "/rejestracja/plan")
    view |> element("#plan-continue") |> render_click()

    assert [organization] = organizations_with(draft.nip)
    assert_redirect(view, "/rejestracja/gotowe?firma=#{organization.id}")
    assert organization.owner_id == user.id
    assert draft_gone?(token)
    assert length(Core.list_active_members(user)) == 2
  end

  test "a company that already exists in Firmowid is founded again, by another person, with the same NIP" do
    {conn, token} = visitor()
    existing = admin_fixture()
    nip = organization_nip(existing)
    finished_draft(token, %{nip: nip})

    {code, _link} = mailed_code(conn)
    conn = enter_code(recycle(conn), code)

    assert [_first, _second] = organizations_with(nip)
    assert %{id: new_id} = Enum.find(organizations_with(nip), &(&1.owner_id != existing.id))
    assert redirected_to(conn) == "/rejestracja/gotowe?firma=#{new_id}"
    assert draft_gone?(token)
  end

  test "changing to an existing address at the last step stays in the flow and founds the company for that account" do
    existing = admin_fixture()
    {conn, token} = visitor()
    draft = finished_draft(token)

    {:ok, view, _html} = live(conn, "/rejestracja/zmien-email")
    view |> form("#email-form", %{email: to_string(existing.email)}) |> render_submit()
    assert_redirect(view, "/rejestracja/konto-istnieje")
    assert {:ok, %{email: email}} = Core.get_onboarding_draft(token)
    assert to_string(email) == to_string(existing.email)

    {:ok, page, _html} = live(recycle(conn), "/rejestracja/konto-istnieje")
    assert has_element?(page, "#password")
    AuthEmailHelpers.drain_sent_emails()
    page |> element("#send-link") |> render_click()
    assert_patch(page, "/rejestracja/sprawdz-skrzynke")

    assert_email_sent(fn email -> send(self(), {:mail, email}) end)
    assert_received {:mail, %{text_body: body}}
    [link_token] = Regex.run(~r{/rejestracja/wejdz/(\S+)}, body, capture: :all_but_first)
    {:ok, %{"code" => code}} = SignInLink.verify(link_token)

    conn = enter_code(recycle(conn), code)
    assert [organization] = organizations_with(draft.nip)
    assert organization.owner_id == existing.id
    assert redirected_to(conn) == "/rejestracja/gotowe?firma=#{organization.id}"
  end

  test "at the last step the password way signs in an account that has one, and sets a password for a new address" do
    existing = admin_fixture()
    {conn, token} = visitor()
    draft = finished_draft(token, %{email: to_string(existing.email)})

    {:ok, view, _html} = live(conn, "/rejestracja/zaloguj")
    assert has_element?(view, "#password", "Zaloguj się hasłem")

    html = view |> element("#password") |> render_click()
    assert html =~ ~s(action="/rejestracja/logowanie/haslem")

    conn = post(recycle(conn), ~p"/rejestracja/logowanie/haslem")
    assert redirected_to(conn) == "/zaloguj-haslem"
    assert %{draft_id: draft_id, from: nil} = LoginIntent.fetch(conn)
    assert draft_id == draft.id

    conn =
      post(recycle(conn), ~p"/auth/user/password/sign_in", %{
        "user" => %{"email" => to_string(existing.email), "password" => valid_user_password()}
      })

    assert [organization] = organizations_with(draft.nip)
    assert organization.owner_id == existing.id
    assert redirected_to(conn) == "/rejestracja/gotowe?firma=#{organization.id}"
    assert draft_gone?(token)
  end

  test "a new address at the last step is offered setting a password, not signing in" do
    {conn, token} = visitor()
    finished_draft(token)

    {:ok, view, _html} = live(conn, "/rejestracja/zaloguj")
    assert has_element?(view, "#password", "Ustaw hasło")
    view |> element("#password") |> render_click()
    assert_redirect(view, "/rejestracja/haslo")
  end

  test "the code screen of a login begun in the middle of the steps shows that step's bars" do
    {conn, token} = visitor()
    finished_draft(token, %{last_step: :company})

    {:ok, view, _html} = live(conn, "/rejestracja/logowanie?z=nip")
    assert render(view) =~ "Krok 2 z 5"

    view |> element("#send-link") |> render_click()
    assert_patch(view, "/rejestracja/sprawdz-skrzynke?z=nip")
    assert render(view) =~ "Krok 2 z 5"
    refute render(view) =~ "Krok 5 z 5"
  end

  test "the screen of the code keeps its address on a reload and sends a new code; the right code after a wrong one lets them in" do
    {conn, token} = visitor()
    draft = finished_draft(token)
    {_first, _link} = mailed_code(conn)

    {:ok, view, html} = live(recycle(conn), "/rejestracja/sprawdz-skrzynke")
    assert html =~ to_string(draft.email)

    view |> element("#send-link") |> render_click()
    assert render(view) =~ "Wysłaliśmy kod jeszcze raz."
    assert has_element?(view, "#send-link[disabled]")
    {code, _link} = received_code()

    wrong = enter_code(recycle(conn), "IIIIII")
    assert redirected_to(wrong) == "/rejestracja/sprawdz-skrzynke?blad=kod"

    conn = enter_code(recycle(wrong), code)
    assert [organization] = organizations_with(draft.nip)
    assert redirected_to(conn) == "/rejestracja/gotowe?firma=#{organization.id}"
  end

  test "a tampered button of the mail leads to the ordinary login and leaves the draft" do
    {conn, token} = visitor()
    finished_draft(token)
    {_code, link_token} = mailed_code(conn)

    assert {:error, {_redirect, %{to: "/zaloguj"}}} =
             live(build_conn(), "/rejestracja/wejdz/#{link_token}x")

    refute draft_gone?(token)
  end

  test "a code for a draft taken back to its first step meanwhile signs in, founds nothing and returns to the step it reached" do
    {conn, token} = visitor()
    draft = finished_draft(token)
    {code, _link} = mailed_code(conn)

    # Another NIP, given in another tab while the screen of the code is open, takes the draft back.
    Ash.Seed.update!(draft, %{last_step: :company})

    conn = post_code(recycle(conn), draft, code)

    assert redirected_to(conn) == "/rejestracja/branza"

    assert error_toast(conn) ==
             registration_text("We couldn't set up the company. Check the earlier steps.")

    assert get_session(conn, :user_token)
    assert organizations_with(draft.nip) == []
    refute draft_gone?(token)

    {:ok, view, _html} = live(recycle(conn), "/rejestracja/branza")
    assert has_element?(view, "#industry-form")
  end

  test "a code at the last step for a company set up on another account signs in, founds nothing and says so" do
    owner = admin_fixture()
    {conn, token} = visitor()
    draft = finished_draft(token, %{user_id: owner.id})
    {code, _link} = mailed_code(conn)

    conn = enter_code(recycle(conn), code)

    assert redirected_to(conn) == "/rejestracja"

    assert error_toast(conn) ==
             registration_text("This company is being set up on another account. Log in with that account to finish it.")

    assert get_session(conn, :user_token)
    assert organizations_with(draft.nip) == []
    assert {:ok, %{user_id: owner_id}} = Core.get_onboarding_draft(token)
    assert owner_id == owner.id
  end

  test "a code login in the middle of the steps returns to that step, and the draft comes back after signing out and in again" do
    {conn, token} = visitor()
    draft = finished_draft(token, %{industry: nil, bills_hourly: nil, last_step: :company})
    email = to_string(draft.email)

    {code, _link} =
      mailed_code(
        conn,
        "/rejestracja/logowanie?z=branza",
        "/rejestracja/sprawdz-skrzynke?z=branza"
      )

    conn = enter_code(recycle(conn), code, "/rejestracja/sprawdz-skrzynke?z=branza")

    assert redirected_to(conn) == "/rejestracja/branza"
    assert organizations_with(draft.nip) == []
    user = Core.get_user_by_email!(email, authorize?: false)
    assert {:ok, %{user_id: user_id}} = Core.get_onboarding_draft(token)
    assert user_id == user.id

    # Signing out forgets the draft in the browser; the ordinary code login brings it back.
    signed_out = conn |> recycle() |> delete("/wyloguj")
    AuthEmailHelpers.drain_sent_emails()

    requested =
      post(recycle(signed_out), ~p"/auth/user/otp/request", %{"user" => %{"email" => email}})

    assert_email_sent(fn mail -> send(self(), {:mail, mail}) end)
    assert_received {:mail, %{text_body: body}}
    [link] = Regex.run(~r{/zaloguj-kodem/(\S+)}, body, capture: :all_but_first)
    {:ok, %{"code" => plain_code}} = FirmowidWeb.Auth.Utilities.SignInCodeLink.verify(link)

    signed_in =
      post(recycle(requested), ~p"/auth/user/otp/sign_in", %{
        "user" => %{"email" => email, "otp" => plain_code}
      })

    assert get_session(signed_in, :user_token)

    {:ok, start, _html} = live(recycle(signed_in), "/rejestracja")
    assert has_element?(start, "#company-card", "Acme")
    start |> element("#start-company") |> render_click()
    assert_patch(start, "/rejestracja/branza")
  end

  test "someone signed in who opens the login of the flow or its screens of the code goes to the plan" do
    conn = log_in_user(build_conn(), admin_fixture())

    for path <- ~w(/rejestracja/zaloguj /rejestracja/sprawdz-skrzynke /rejestracja/zmien-email) do
      assert {:error, {:live_redirect, %{to: "/rejestracja/plan"}}} = live(conn, path), path
    end
  end

  defp organization_nip(user), do: Core.load_member(user).member.organization.nip
end
