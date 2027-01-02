defmodule FirmowidWeb.Onboarding.Views.AccountTest do
  @moduledoc "The first screens of the sign-up flow: the account, by Google, a code or a password."

  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  alias Firmowid.Analytics
  alias Firmowid.Core
  alias Firmowid.Core.Services.CompanyLookupRateLimiter
  alias Firmowid.Test.Support.AuthEmailHelpers
  alias FirmowidWeb.Onboarding.Views.Account

  @moduletag capture_log: true

  setup :set_swoosh_global

  setup do
    # The visitors of the tests share one address, and its limit.
    :ets.delete_all_objects(CompanyLookupRateLimiter)
    :ok
  end

  defp user_without_company do
    Core.register_with_password!(%{email: unique_user_email(), password: valid_user_password()},
      authorize?: false,
      actor: %{}
    )
  end

  # The visitor asks for a code on the screen of the address; what the mail brought is returned.
  defp request_code(email) do
    AuthEmailHelpers.drain_sent_emails()
    {:ok, view, _html} = live(build_conn(), "/rejestracja/e-mail")
    view |> form("#email-form", %{email: email}) |> render_submit()
    conn = follow_trigger_action(form(view, "#code-address-form"), build_conn())
    assert redirected_to(conn) == "/rejestracja/kod"
    conn = get(recycle(conn), "/rejestracja/kod")
    # Loaded again, as after a lost connection, it is still the screen of the code.
    {:ok, _reloaded, html} = live(recycle(conn), "/rejestracja/kod")
    assert html =~ email
    {:ok, view, _html} = live(conn)

    # A request of the sign-up leads the e-mail's button to the sign-up's screen of the code.
    assert_received {:email, %{text_body: text}}
    assert text =~ "/rejestracja/kod\n"

    {view, AuthEmailHelpers.code_in(text)}
  end

  # The form of the address and the password, for a new address.
  defp choose_password(email, password) do
    AuthEmailHelpers.drain_sent_emails()
    {:ok, view, _html} = live(build_conn(), "/rejestracja/haslo")
    form = form(view, "#password-form", %{user: %{email: email, password: password}})
    render_submit(form)
    follow_trigger_action(form, build_conn())
  end

  defp sign_in_with_password(email, password) do
    post(build_conn(), ~p"/auth/user/password/sign_in", %{
      "user" => %{"email" => email, "password" => password}
    })
  end

  defp post_code(conn, email, code) do
    post(conn, ~p"/auth/user/otp/sign_in", %{
      "user" => %{"email" => email, "otp" => code},
      "strona" => "rejestracja"
    })
  end

  test "the entrance to the sign-up is counted on the first screen, before there is an account" do
    config =
      PostHog.Config.validate!(
        supervisor_name: PostHog,
        api_key: "phc_test",
        test_mode: true,
        before_send: &Analytics.geoip/1
      )

    start_supervised!(PostHog.Supervisor.child_spec(config))

    for path <- ["/rejestracja", "/rejestracja/haslo"] do
      conn = put_connect_params(build_conn(), %{"referrer_path" => "/cennik"})
      {:ok, _view, _html} = live(conn, path)
    end

    assert [entrance] =
             Enum.filter(PostHog.Test.all_captured(), &(&1.event == "registration_page_viewed"))

    assert entrance.properties["returned_after_error"] == false
    assert entrance.properties["referrer_path"] == "/cennik"
  end

  # The test client always connects with no earlier mounts, so the view is mounted by hand here.
  test "a screen is counted when the page opens, and not again when it reconnects" do
    start_supervised!(
      PostHog.Supervisor.child_spec(
        PostHog.Config.validate!(supervisor_name: PostHog, api_key: "phc_test", test_mode: true)
      )
    )

    for screen <- [:account, :email, :password], mounts <- [0, 1, 2] do
      socket = %Phoenix.LiveView.Socket{
        assigns: %{__changed__: %{}, flash: %{}, live_action: screen},
        private: %{connect_params: %{"_mounts" => mounts}, live_temp: %{}},
        transport_pid: self()
      }

      {:ok, socket} = Account.mount(%{}, %{}, socket)
      {:noreply, _socket} = Account.handle_params(%{}, "/rejestracja", socket)
    end

    counted =
      for %{event: "registration_step_viewed"} = event <- PostHog.Test.all_captured(),
          do: event.properties["step"]

    assert Enum.sort(counted) == ["account", "email", "password"]
  end

  test "the first screen offers Google, a code and a password, and no way that is not one of them" do
    {:ok, view, html} = live(build_conn(), "/rejestracja")

    assert html =~ "Załóż konto"
    assert has_element?(view, "form[action='/rejestracja/google']")
    assert has_element?(view, "#email-option")
    assert has_element?(view, "#password-option")
    refute has_element?(view, "#create-account")
    assert has_element?(view, "a[href='/zaloguj']")
  end

  test "a new address gets an account by the code, and goes on to the welcome screen" do
    email = unique_user_email()
    {_view, code} = request_code(email)

    conn = post_code(build_conn(), email, code)

    assert get_session(conn, :user_token)
    assert redirected_to(conn) == "/czasosledz"
    assert {:ok, user} = Core.get_user_by_email(email, authorize?: false)
    assert user.confirmed_at

    assert {:error, {:redirect, %{to: "/rejestracja/start"}}} =
             live(recycle(conn), "/organizacja")
  end

  test "an address that has an account is logged in by the code, with no word of it" do
    user = user_fixture()
    email = to_string(user.email)
    {view, code} = request_code(email)

    refute render(view) =~ "ma już konto"
    conn = post_code(build_conn(), email, code)

    assert get_session(conn, :user_token)
    assert redirected_to(conn) == "/czasosledz"
  end

  test "a wrong code is told on the screen of the code, and the right one still works" do
    email = unique_user_email()
    {_view, code} = request_code(email)

    conn = post_code(build_conn(), email, "IIIIII")
    assert redirected_to(conn) == "/rejestracja/kod?blad=kod"

    # Loaded again there is no attempt in the cells, so nothing is called wrong.
    shown = get(recycle(conn), "/rejestracja/kod?blad=kod")
    {:ok, reloaded, _html} = live(recycle(shown), "/rejestracja/kod?blad=kod")
    refute has_element?(reloaded, "#code-notice")
    refute get_session(conn, :user_token)

    {:ok, view, _html} = live(recycle(conn), "/rejestracja/kod?blad=kod")
    assert has_element?(view, "#code-notice[data-kind=error]")
    view |> element("#code-notice button") |> render_click()
    refute has_element?(view, "#code-notice")

    assert get_session(post_code(build_conn(), email, code), :user_token)
  end

  test "after five wrong attempts the code is not tried any more, even the right one" do
    email = unique_user_email()
    {_view, code} = request_code(email)

    for _attempt <- 1..5,
        do: assert(redirected_to(post_code(build_conn(), email, "IIIIII")) =~ "blad=kod")

    limited = post_code(build_conn(), email, code)

    assert redirected_to(limited) == "/rejestracja/kod?blad=limit"
    refute get_session(limited, :user_token)
  end

  test "the screen of the code needs the address it was sent to, and a new code is asked for no more than once in 30 seconds" do
    assert {:error, {:live_redirect, %{to: "/rejestracja/e-mail"}}} =
             live(build_conn(), "/rejestracja/kod")

    {view, _code} = request_code(unique_user_email())
    assert has_element?(view, "#send-again:not([disabled])") == false
    assert has_element?(view, "#send-again[disabled]")
  end

  test "an address that is not one is refused on the screen of the address" do
    {:ok, view, _html} = live(build_conn(), "/rejestracja/e-mail")
    AuthEmailHelpers.drain_sent_emails()

    view |> form("#email-form", %{email: "jan"}) |> render_submit()

    assert has_element?(view, "#email-notice[data-kind=error]")
    refute_email_sent()
  end

  test "a new address and a password make no account until the code, then a confirmed one with that password" do
    email = unique_user_email()
    conn = choose_password(email, "dluzsze-haslo-123")

    assert redirected_to(conn) == "/rejestracja/kod"
    refute get_session(conn, :user_token)
    assert {:error, _not_found} = Core.get_user_by_email(email, authorize?: false)

    {:ok, _view, html} = live(recycle(conn), "/rejestracja/kod")
    assert html =~ email
    refute html =~ "argon2"

    # A wrong code and a new one keep the password.
    conn = post_code(recycle(conn), email, "IIIIII")
    assert redirected_to(conn) == "/rejestracja/kod?blad=kod"
    AuthEmailHelpers.drain_sent_emails()
    conn = post(recycle(conn), "/rejestracja/haslo/kod")
    assert redirected_to(conn) == "/rejestracja/kod"
    code = AuthEmailHelpers.extract_code_from_email!()

    conn = post_code(recycle(conn), email, code)

    assert get_session(conn, :user_token)
    assert Core.get_user_by_email!(email, authorize?: false).confirmed_at
    assert get_session(sign_in_with_password(email, "dluzsze-haslo-123"), :user_token)

    assert {:error, {:redirect, %{to: "/rejestracja/start"}}} =
             live(recycle(conn), "/organizacja")
  end

  test "a password waits for its own address only, and no longer once the code is chosen" do
    chosen_for = unique_user_email()
    other = unique_user_email()
    conn = choose_password(chosen_for, "kolejka123456")
    code = AuthEmailHelpers.extract_code_from_email!()

    # The session still holds the password when it types the code of another address.
    {_view, other_code} = request_code(other)
    assert conn |> recycle() |> post_code(other, other_code) |> get_session(:user_token)
    refute other |> sign_in_with_password("kolejka123456") |> get_session(:user_token)

    # Then, on the screen of the address, it chooses the code for the first one.
    chose_code = conn |> recycle() |> post(~p"/rejestracja/kod", %{"email" => chosen_for})
    assert chose_code |> recycle() |> post_code(chosen_for, code) |> get_session(:user_token)
    refute chosen_for |> sign_in_with_password("kolejka123456") |> get_session(:user_token)
  end

  test "the code typed in another browser makes an account without the password" do
    email = unique_user_email()
    choose_password(email, "haslo-obcej-osoby-1")
    code = AuthEmailHelpers.extract_code_from_email!()

    assert get_session(post_code(build_conn(), email, code), :user_token)

    assert is_nil(Core.get_user_by_email!(email, authorize?: false).hashed_password)
    refute get_session(sign_in_with_password(email, "haslo-obcej-osoby-1"), :user_token)
  end

  test "a code never gives an account that exists the password typed before it" do
    user = user_fixture()
    Ash.Seed.update!(user, %{confirmed_at: DateTime.utc_now()})
    email = to_string(user.email)
    AuthEmailHelpers.drain_sent_emails()
    # As when the account was made after the screen asked whether there is one.
    conn =
      post(build_conn(), "/rejestracja/haslo", %{
        "user" => %{"email" => email, "password" => "haslo-obcej-osoby-1"}
      })

    code = AuthEmailHelpers.extract_code_from_email!()
    assert get_session(post_code(recycle(conn), email, code), :user_token)

    assert get_session(sign_in_with_password(email, valid_user_password()), :user_token)
    refute get_session(sign_in_with_password(email, "haslo-obcej-osoby-1"), :user_token)
  end

  test "an address that has an account is logged in by its password, in the same form" do
    user = user_fixture()
    {:ok, view, _html} = live(build_conn(), "/rejestracja/haslo")

    form =
      form(view, "#password-form", %{
        user: %{email: to_string(user.email), password: valid_user_password()}
      })

    render_submit(form)
    conn = follow_trigger_action(form, build_conn())

    assert get_session(conn, :user_token)
  end

  test "an address that has an account and another password is told so, and the notice leads to the code" do
    user = user_fixture()
    {:ok, view, _html} = live(build_conn(), "/rejestracja/haslo")

    form =
      form(view, "#password-form", %{
        user: %{email: to_string(user.email), password: String.reverse(valid_user_password())}
      })

    render_submit(form)
    conn = follow_trigger_action(form, build_conn())

    refute get_session(conn, :user_token)
    assert redirected_to(conn) == "/rejestracja/haslo"

    {:ok, view, _html} = live(recycle(conn), "/rejestracja/haslo")
    assert has_element?(view, "#email-taken-notice[data-kind=error]")
    assert has_element?(view, "#email-taken-notice a[href='/rejestracja/e-mail']")
    assert has_element?(view, "input[name='user[email]'][value='#{user.email}']")
  end

  test "a password of fewer than 8 characters makes no account" do
    {:ok, view, _html} = live(build_conn(), "/rejestracja/haslo")

    view
    |> form("#password-form", %{
      user: %{email: unique_user_email(), password: String.slice(valid_user_password(), 0, 7)}
    })
    |> render_submit()

    assert has_element?(view, "#password-notice[data-kind=error]")
  end

  test "someone with an account goes past the first screens: with a company into the app, without one to the welcome screen" do
    assert {:error, {:redirect, %{to: app}}} =
             live(log_in_user(build_conn(), user_fixture()), "/rejestracja")

    refute app =~ "/rejestracja"

    conn = log_in_user(build_conn(), user_without_company())
    assert {:error, {:redirect, %{to: "/organizacja"}}} = live(conn, "/rejestracja")
    assert {:error, {:redirect, %{to: "/rejestracja/start"}}} = live(conn, "/organizacja")
  end

  test "a visitor without an account who opens a later step is sent to the first screen" do
    for path <-
          ~w(/rejestracja/start /rejestracja/nip /rejestracja/ksef /rejestracja/bank /rejestracja/plan) do
      assert {:error, {:live_redirect, %{to: "/rejestracja"}}} = live(build_conn(), path)
    end
  end
end
