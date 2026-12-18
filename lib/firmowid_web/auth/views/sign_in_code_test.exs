defmodule FirmowidWeb.Auth.Views.SignInCodeTest do
  @moduledoc "Signing in, and creating an account, with a code sent by email."

  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.AuthEmailHelpers, only: [drain_sent_emails: 0]
  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  alias AshAuthentication.Oauth2Server.PKCE
  alias AshAuthentication.Oauth2Server.Register
  alias AshAuthentication.TokenResource
  alias Firmowid.Core
  alias Firmowid.Core.Terms
  alias Firmowid.Core.Token
  alias Firmowid.Core.User
  alias Firmowid.Oauth2Server
  alias FirmowidWeb.Auth.Utilities.SignInCodeLink

  require Ash.Query

  test "a code signs in to an existing account, remembers the browser and leaves the account as it is",
       %{conn: conn} do
    user = user_fixture()
    user = Ash.Seed.update!(user, %{confirmed_at: DateTime.utc_now()})
    email = to_string(user.email)

    conn = conn |> request_code(email) |> sign_in(email, received_code(email))

    assert get_session(conn, :user_token)
    assert %{max_age: max_age} = conn.resp_cookies["remember_me"]
    assert max_age == 30 * 24 * 60 * 60
    signed_in = user_by_email(email)
    assert signed_in.id == user.id
    assert signed_in.hashed_password == user.hashed_password
  end

  test "a code signs in to an existing account whose address was typed in another case", %{
    conn: conn
  } do
    user = user_fixture()
    email = String.upcase(to_string(user.email))

    conn = conn |> request_code(email) |> sign_in(email, received_code(to_string(user.email)))

    assert get_session(conn, :user_token)
    assert user_by_email(to_string(user.email)).id == user.id
  end

  test "a code takes over an unconfirmed account: confirms it and ends its password and sessions",
       %{
         conn: conn
       } do
    user = user_fixture()
    assert is_nil(user.confirmed_at)
    old_token = user.__metadata__.token
    email = to_string(user.email)

    conn = conn |> request_code(email) |> sign_in(email, received_code(email))

    assert get_session(conn, :user_token)
    claimed = user_by_email(email)
    assert claimed.id == user.id
    assert claimed.confirmed_at
    assert is_nil(claimed.hashed_password)
    assert TokenResource.token_revoked?(Token, old_token)
    refute TokenResource.token_revoked?(Token, get_session(conn, :user_token))
  end

  test "a code leaves the password of a confirmed account with an unfinished email change", %{
    conn: conn
  } do
    user = Ash.Seed.update!(user_fixture(), %{confirmed_at: DateTime.utc_now()})
    email = to_string(user.email)

    Core.change_email!(
      user,
      %{email: unique_user_email(), current_password: valid_user_password()},
      actor: user
    )

    conn = conn |> request_code(email) |> sign_in(email, received_code(email))

    assert get_session(conn, :user_token)
    signed_in = user_by_email(email)
    assert signed_in.id == user.id
    assert signed_in.hashed_password == user.hashed_password
  end

  test "a crafted address answers with a page, not an error", %{conn: conn} do
    conn =
      post(conn, ~p"/auth/user/otp/sign_in", %{"user" => %{"email" => ["x"], "otp" => "IIIIII"}})

    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    assert {:error, {:redirect, %{to: "/zaloguj"}}} = live(recycle(conn), ~p"/zaloguj-kodem")

    conn = post(build_conn(), ~p"/auth/user/otp/sign_in", %{"user" => "x"})
    assert redirected_to(conn)
  end

  test "a wrong code signs in to nothing and leaves an unconfirmed account as it is", %{
    conn: conn
  } do
    user = user_fixture()
    email = to_string(user.email)
    conn = request_code(conn, email)
    received_code(email)

    conn = sign_in(conn, email, "IIIIII")

    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    refute get_session(conn, :user_token)
    refute Map.has_key?(conn.resp_cookies, "remember_me")
    unchanged = user_by_email(email)
    assert is_nil(unchanged.confirmed_at)
    assert unchanged.hashed_password == user.hashed_password
  end

  test "the rendered request and code forms sign a new address in and land in onboarding", %{
    conn: conn
  } do
    email = unique_user_email()

    {:ok, login, _html} = live(conn, ~p"/zaloguj")

    conn =
      login
      |> form("#sign_in_code_request_form", user: %{email: email})
      |> submit_form(conn)

    assert redirected_to(conn) == ~p"/zaloguj-kodem"

    {:ok, code_page, html} = live(recycle(conn), ~p"/zaloguj-kodem")
    assert html =~ email

    # The page cannot tell whether the address has an account, so it says what the code does without one.
    assert has_element?(code_page, "#sign-in-code-new-account")

    assert has_element?(
             code_page,
             "#sign_in_code_form input[name='user[email]'][value='#{email}']"
           )

    received_code(email)

    # The plain "send a new code" form on this page asks for another code.
    conn =
      code_page
      |> form("#new_sign_in_code_form", user: %{email: email})
      |> submit_form(recycle(conn))

    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    code = received_code(email)
    assert_code_matches_input!(html, code)

    # submit_form shallow-merges nested form data over the form's own values,
    # which would drop the hidden email field from the defaults, so both fields
    # are given; the hidden field's rendered value is asserted above.
    conn =
      code_page
      |> form("#sign_in_code_form", user: %{email: email, otp: code})
      |> submit_form(recycle(conn))

    assert get_session(conn, :user_token)

    created = user_by_email(email)
    assert created.confirmed_at
    assert is_nil(created.hashed_password)
    assert created.terms_accepted_version == Terms.version()

    # A new account has no company yet, so its home page sends it to onboarding.
    assert {:error, {:redirect, %{to: "/organizacja"}}} = live(recycle(conn), redirected_to(conn))

    # ...and the old page that creates a company hands it over to the sign-up flow.
    assert {:error, {:redirect, %{to: "/rejestracja"}}} =
             live(recycle(conn), ~p"/organizacja")

    {:ok, start, _html} = live(recycle(conn), ~p"/rejestracja")
    assert has_element?(start, "#start-account", email)
  end

  test "a code works only once", %{conn: conn} do
    user = user_fixture()
    user = Ash.Seed.update!(user, %{confirmed_at: DateTime.utc_now()})
    email = to_string(user.email)
    conn = request_code(conn, email)
    code = received_code(email)
    conn = sign_in(conn, email, code)
    assert get_session(conn, :user_token)

    conn = sign_in(fresh_browser_conn(), email, code)

    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    refute get_session(conn, :user_token)
    refute Map.has_key?(conn.resp_cookies, "remember_me")
  end

  test "an expired code is refused and creates no account", %{conn: conn} do
    email = unique_user_email()
    conn = request_code(conn, email)
    code = received_code(email)
    expire_otp_tokens!(email, code)
    conn = sign_in(conn, email, code)

    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    refute get_session(conn, :user_token)
    assert is_nil(user_by_email(email))
  end

  test "opening the email link twice signs nobody in and the code still works afterwards", %{
    conn: conn
  } do
    email = unique_user_email()
    request_code(conn, email)
    %{code: code, link_path: path} = received_email(email)

    {:ok, first_page, _html} = live(build_conn(), path)

    assert has_element?(
             first_page,
             ~s|#sign_in_code_form input[name="user[otp]"][value="#{code}"]|
           )

    assert has_element?(
             first_page,
             ~s|#sign_in_code_form input[name="user[email]"][value="#{email}"]|
           )

    {:ok, _second_page, _html} = live(build_conn(), path)

    assert is_nil(user_by_email(email))

    conn = sign_in(build_conn(), email, code)
    assert get_session(conn, :user_token)
    assert user_by_email(email)
  end

  test "a forged email link redirects to the sign-in page with the expired-link message" do
    assert {:error, {:redirect, %{to: "/zaloguj", flash: flash}}} =
             live(build_conn(), "/zaloguj-kodem/not-a-real-token")

    assert flash["error"] == "Link wygasł. Poproś o nowy kod."
  end

  test "a fourth code request within ten minutes is refused, another address still gets one", %{
    conn: conn
  } do
    email = unique_user_email()

    for _request <- 1..3 do
      conn = request_code(conn, email)
      assert redirected_to(conn) == ~p"/zaloguj-kodem"
      received_code(email)
    end

    conn = request_code(conn, String.upcase(email))

    assert redirected_to(conn) == ~p"/zaloguj"

    rate_limit_message = Phoenix.Flash.get(conn.assigns.flash, :error)
    assert is_binary(rate_limit_message) and rate_limit_message != ""

    assert_no_email_sent()

    other = unique_user_email()
    conn = request_code(build_conn(), other)
    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    assert received_code(other)
  end

  test "a code sent to one address cannot sign in to another address's account", %{conn: conn} do
    user = user_fixture()
    assert is_nil(user.confirmed_at)
    other_email = to_string(user.email)
    code_address = unique_user_email()
    conn = request_code(conn, code_address)
    code = received_code(code_address)
    count = user_count()
    conn = sign_in(conn, other_email, code)

    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    refute get_session(conn, :user_token)
    assert user_count() == count
    assert is_nil(user_by_email(code_address))

    unchanged = user_by_email(other_email)
    assert unchanged.id == user.id
    assert is_nil(unchanged.confirmed_at)
    assert unchanged.hashed_password == user.hashed_password
  end

  test "a spaced, mixed-case address and a lowercase code sign in to the same account", %{
    conn: conn
  } do
    email = unique_user_email()
    typed = "  #{String.upcase(email)} "
    conn = request_code(conn, typed)
    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    code = received_code_from_any_email()
    conn = sign_in(conn, typed, String.downcase(code))
    assert get_session(conn, :user_token)
    first = user_by_email(email)
    assert first

    conn = request_code(build_conn(), email)
    code = received_code_from_any_email()
    conn = sign_in(conn, email, code)

    assert get_session(conn, :user_token)
    assert user_by_email(email).id == first.id
    assert email |> users_by_email() |> length() == 1
  end

  test "requesting a code changes no account and answers the same for known and unknown addresses",
       %{conn: conn} do
    user = user_fixture()
    user = Ash.Seed.update!(user, %{confirmed_at: DateTime.utc_now()})
    email = to_string(user.email)
    unknown = unique_user_email()
    count = user_count()

    conn = request_code(conn, email)
    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    assert received_code(email)

    conn = request_code(build_conn(), unknown)
    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    assert received_code(unknown)

    assert user_count() == count
    unchanged = user_by_email(email)
    assert unchanged.confirmed_at == user.confirmed_at
    assert unchanged.hashed_password == user.hashed_password
  end

  test "a wrong code shows its message on the code page, and too many attempts a distinct one", %{
    conn: conn
  } do
    email = unique_user_email()
    conn = request_code(conn, email)
    code = received_code(email)
    conn = sign_in(conn, email, "IIIIII")
    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    wrong_code_message = Phoenix.Flash.get(conn.assigns.flash, :error)
    assert is_binary(wrong_code_message) and wrong_code_message != ""

    {:ok, _page, html} = live(recycle(conn), ~p"/zaloguj-kodem")
    assert html =~ email
    assert html =~ wrong_code_message

    for _attempt <- 1..4, do: sign_in(conn, email, "IIIIII")

    conn = sign_in(conn, email, code)
    assert redirected_to(conn) == ~p"/zaloguj-kodem"
    refute get_session(conn, :user_token)
    assert is_nil(user_by_email(email))

    too_many_attempts_message = Phoenix.Flash.get(conn.assigns.flash, :error)
    assert is_binary(too_many_attempts_message) and too_many_attempts_message != ""
    assert too_many_attempts_message != wrong_code_message

    {:ok, _page, html} = live(recycle(conn), ~p"/zaloguj-kodem")
    assert html =~ email
    assert html =~ too_many_attempts_message
  end

  test "the owner of an organization without a plan is denied a code sign-in", %{conn: conn} do
    admin = admin_fixture()
    expire_subscription!(admin.member.organization_id)
    email = to_string(admin.email)
    conn = conn |> request_code(email) |> sign_in(email, received_code(email))

    assert redirected_to(conn) =~ ~p"/abonament-wygasl"
    refute get_session(conn, :user_token)
    assert %{max_age: 0} = conn.resp_cookies["remember_me"]
  end

  test "a member of an organization without a plan is denied a code sign-in", %{conn: conn} do
    admin = admin_fixture()
    member = user_in_org_fixture(admin.member.organization_id)
    expire_subscription!(admin.member.organization_id)
    email = to_string(member.email)
    conn = conn |> request_code(email) |> sign_in(email, received_code(email))

    assert redirected_to(conn) == ~p"/konto-wylaczone"
    refute get_session(conn, :user_token)
    assert %{max_age: 0} = conn.resp_cookies["remember_me"]
  end

  test "a pending connecting client survives a wrong attempt and a code sign-in" do
    {:ok, client, _response} =
      Register.register(Oauth2Server, %{
        "client_name" => "ChatGPT",
        "redirect_uris" => ["https://chatgpt.example/connector/oauth/callback"],
        "grant_types" => ["authorization_code", "refresh_token"],
        "response_types" => ["code"],
        "token_endpoint_auth_method" => "none"
      })

    verifier = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    authorize_path = authorize_path(client, verifier)
    email = unique_user_email()
    conn = get(build_conn(), authorize_path)
    assert redirected_to(conn) =~ ~p"/zaloguj"

    {:ok, _login, login_html} = live(recycle(conn), ~p"/zaloguj")
    assert login_html =~ "ChatGPT"

    conn = request_code(recycle(conn), email)
    code = received_code(email)
    conn = sign_in(conn, email, "IIIIII")
    assert redirected_to(conn) == ~p"/zaloguj-kodem"

    {:ok, _code_page, code_html} = live(recycle(conn), ~p"/zaloguj-kodem")
    assert code_html =~ "ChatGPT"

    conn = sign_in(conn, email, code)
    assert get_session(conn, :user_token)
    assert redirected_to(conn) == authorize_path

    conn = get(recycle(conn), authorize_path)
    assert redirected_to(conn) == ~p"/organizacja"

    {:ok, onboarding, html} = live(recycle(conn), ~p"/organizacja")
    assert html =~ "ChatGPT"
    assert has_element?(onboarding, "#choose-owner")
  end

  test "taking over an unconfirmed account ends its remember-me token", %{conn: conn} do
    user = user_fixture()
    assert is_nil(user.confirmed_at)

    {:ok, squatter_token, _claims} =
      AshAuthentication.Jwt.token_for_user(user, %{"purpose" => "remember_me"}, purpose: :remember_me)

    email = to_string(user.email)
    conn = conn |> request_code(email) |> sign_in(email, received_code(email))
    assert get_session(conn, :user_token)
    assert user_by_email(email).confirmed_at

    conn =
      build_conn()
      |> put_req_cookie("remember_me", squatter_token)
      |> get(~p"/czasosledz")

    assert redirected_to(conn) == ~p"/zaloguj"
  end

  test "a passwordless account gets the invalid-credentials message from the password form", %{
    conn: conn
  } do
    email = unique_user_email()
    conn = conn |> request_code(email) |> sign_in(email, received_code(email))
    assert get_session(conn, :user_token)
    assert is_nil(user_by_email(email).hashed_password)

    {:ok, password_page, _html} = live(build_conn(), ~p"/zaloguj-haslem")

    conn =
      password_page
      |> form("#login_form", user: %{email: email, password: valid_user_password()})
      |> submit_form(build_conn())

    assert redirected_to(conn) == ~p"/zaloguj-haslem"
    password_message = Phoenix.Flash.get(conn.assigns.flash, :error)
    assert is_binary(password_message) and password_message != ""
    refute get_session(conn, :user_token)
  end

  # The sign-in page's "Send me a sign-in code" form. Earlier emails, such as a fixture's
  # confirmation, are dropped so the code's comes first.
  defp request_code(conn, email) do
    drain_sent_emails()

    post(conn, ~p"/auth/user/otp/request", %{"user" => %{"email" => email}})
  end

  defp sign_in(conn, email, code) do
    post(recycle(conn), ~p"/auth/user/otp/sign_in", %{
      "user" => %{"email" => email, "otp" => code}
    })
  end

  defp received_code(email), do: received_email(email).code

  defp received_email(email) do
    assert_email_sent(fn sent -> send(self(), {:sent, sent}) end)
    assert_received {:sent, %{to: [{_name, ^email}], text_body: body}}

    code_and_link_path(body, email)
  end

  # The code comes from the signed link in the email, verified the same way the
  # page verifies it, so the wording of the email around it cannot break this.
  defp code_and_link_path(body, expected_email \\ nil) do
    [token] = Regex.run(~r{/zaloguj-kodem/(\S+)}, body, capture: :all_but_first)
    {:ok, %{"email" => link_email, "code" => code}} = SignInCodeLink.verify(token)

    if expected_email, do: assert(link_email == expected_email)

    %{code: code, link_path: "/zaloguj-kodem/" <> token}
  end

  defp assert_code_matches_input!(html, code) do
    [input] = Regex.run(~r/<input[^>]*name="user\[otp\]"[^>]*>/, html)
    [maxlength] = Regex.run(~r/maxlength="(\d+)"/, input, capture: :all_but_first)
    [pattern] = Regex.run(~r/pattern="([^"]+)"/, input, capture: :all_but_first)

    assert String.length(code) == String.to_integer(maxlength)
    assert Regex.match?(~r/\A(?:#{pattern})\z/, code)
  end

  defp user_by_email(email) do
    User
    |> Ash.Query.filter(email == ^email)
    |> Ash.read_one!(authorize?: false)
  end

  # A browser that has only visited the sign-in page: a real session and CSRF
  # token, but nobody signed in.
  defp fresh_browser_conn do
    build_conn() |> get(~p"/zaloguj") |> recycle()
  end

  # Ages only this address's OTP token: its jti is deterministic from the
  # address and the code (see AshAuthentication.Strategy.Otp).
  defp expire_otp_tokens!(email, code) do
    strategy = AshAuthentication.Info.strategy!(User, :otp)
    normalized = code |> String.trim() |> String.upcase()

    jti =
      AshAuthentication.Strategy.Otp.compute_deterministic_jti_for_identity(
        strategy,
        email,
        normalized
      )

    past = DateTime.shift(DateTime.utc_now(), hour: -1)

    # sobelow_skip ["SQL.Query"]
    # Hardcoded test SQL with the timestamp and jti bound as parameters; no user input.
    result =
      Firmowid.Repo.query!(
        "UPDATE tokens SET expires_at = $1 WHERE purpose = 'otp' AND jti = $2",
        [past, jti]
      )

    assert result.num_rows == 1
  end

  defp received_code_from_any_email do
    assert_email_sent(fn sent -> send(self(), {:sent, sent}) end)
    assert_received {:sent, %{text_body: body}}

    code_and_link_path(body).code
  end

  defp expire_subscription!(organization_id) do
    organization = Core.get_organization!(organization_id, authorize?: false)

    Core.update_organization_billing_plan!(organization, %{billing_plan: :no_plan}, authorize?: false)
  end

  defp user_count, do: Ash.count!(User, authorize?: false)

  defp users_by_email(email) do
    User
    |> Ash.Query.filter(email == ^email)
    |> Ash.read!(authorize?: false)
  end

  defp authorize_path(client, verifier) do
    "/oauth/authorize?" <>
      URI.encode_query(%{
        "client_id" => client.id,
        "response_type" => "code",
        "redirect_uri" => "https://chatgpt.example/connector/oauth/callback",
        "code_challenge" => PKCE.challenge(verifier),
        "code_challenge_method" => "S256",
        "scope" => "mcp"
      })
  end
end
