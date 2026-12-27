defmodule FirmowidWeb.Auth.Controllers.GoogleSignInTest do
  @moduledoc """
  Signs in with Google through the real strategy, against a stand-in for Google's
  endpoints.
  """

  # Swaps the application's Google credentials and HTTP adapter.
  use FirmowidWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias AshAuthentication.Jwt
  alias Assent.HTTPAdapter.HTTPResponse
  alias Firmowid.Core
  alias Firmowid.Core.User
  alias FirmowidWeb.Auth.Utilities.Navigation

  require Ash.Query

  @google_failed "Nie udało się zalogować przez Google. Spróbuj ponownie."
  @google_password_account "Ten adres email ma już konto z hasłem. Aby zalogować się przez Google, najpierw zresetuj hasło."

  @stable_google_sub "google-stable-sub"
  @google_not_connected "Nie udało się połączyć tego konta Google."

  defmodule FakeGoogle do
    @moduledoc """
    Answers the strategy's requests to Google. The authorization step happens in
    the browser, so the test hands the request's nonce back as the code, and the
    ID token carries it.
    """
    @behaviour Assent.HTTPAdapter

    @issuer "https://accounts.google.com"
    @token_endpoint "https://oauth2.googleapis.com/token"
    @jwks_uri "https://www.googleapis.com/oauth2/v3/certs"

    @impl true
    def request(:get, @issuer <> "/.well-known/openid-configuration", _body, _headers, _opts) do
      json(%{
        "issuer" => @issuer,
        "authorization_endpoint" => @issuer <> "/o/oauth2/v2/auth",
        "token_endpoint" => @token_endpoint,
        "jwks_uri" => @jwks_uri,
        "id_token_signing_alg_values_supported" => ["RS256"],
        "token_endpoint_auth_methods_supported" => ["client_secret_post"]
      })
    end

    def request(:get, @jwks_uri, _body, _headers, opts) do
      {_fields, key} = opts |> Keyword.fetch!(:key) |> JOSE.JWK.to_public_map()
      json(%{"keys" => [Map.merge(key, %{"kid" => "test", "alg" => "RS256", "use" => "sig"})]})
    end

    def request(:post, @token_endpoint, body, _headers, opts) do
      %{"code" => nonce} = URI.decode_query(body)
      now = System.system_time(:second)

      claims = %{
        "iss" => @issuer,
        "aud" => "test-client-id",
        # Real Google subjects are stable per account and independent of the
        # current email, so the stand-in must be too: a changing subject would
        # link a second identity instead of resolving the existing one. A test
        # of another Google account passes its own.
        "sub" => Keyword.get(opts, :sub, "google-stable-sub"),
        "iat" => now,
        "exp" => now + 300,
        "nonce" => nonce,
        "email" => opts[:email],
        "email_verified" => Keyword.get(opts, :email_verified, true)
      }

      {_fields, id_token} =
        opts
        |> Keyword.fetch!(:key)
        |> JOSE.JWT.sign(%{"alg" => "RS256", "kid" => "test"}, claims)
        |> JOSE.JWS.compact()

      json(%{
        "access_token" => "test-access-token",
        "token_type" => "Bearer",
        "id_token" => id_token
      })
    end

    defp json(body) do
      {:ok,
       %HTTPResponse{
         status: 200,
         headers: [{"content-type", "application/json"}],
         body: Jason.encode!(body)
       }}
    end
  end

  setup_all do
    %{key: JOSE.JWK.generate_key({:rsa, 2048})}
  end

  setup %{key: key} do
    user = Ash.Seed.update!(user_fixture(), %{confirmed_at: DateTime.utc_now()})

    put_env(:firmowid, :google_client_id, "test-client-id")
    put_env(:firmowid, :google_client_secret, "test-client-secret")

    put_env(
      :ash_authentication,
      :http_adapter,
      {FakeGoogle, key: key, email: to_string(user.email)}
    )

    %{user: user}
  end

  test "a sign-in remembers the browser, and still counts as fresh", %{conn: conn} do
    conn = google_sign_in(conn)

    assert redirected_to(conn) == "/czasosledz"

    assert %{value: token, http_only: true, same_site: "Lax", max_age: max_age} =
             conn.resp_cookies["remember_me"]

    assert max_age == 30 * 24 * 60 * 60
    {:ok, claims} = conn |> get_session(:user_token) |> Jwt.peek()
    refute Map.has_key?(claims, "remembered")

    assert {:ok, _lv, _html} =
             build_conn() |> put_req_cookie("remember_me", token) |> live(~p"/czasosledz")
  end

  describe "connecting Google in the settings" do
    test "connects the account's own address and does not start remembering the browser", %{
      conn: conn,
      user: user
    } do
      conn = conn |> log_in_user(user) |> connect_google()

      assert conn.assigns.current_user.id == user.id
      assert get_session(conn, :user_token)
      refute Map.has_key?(conn.resp_cookies, "remember_me")
      assert linked_google_accounts(user) == [@stable_google_sub]
    end

    test "another Google account with the same address replaces the connected one", %{
      conn: conn,
      key: key,
      user: user
    } do
      assert build_conn() |> google_sign_in() |> get_session(:user_token)

      put_env(
        :ash_authentication,
        :http_adapter,
        {FakeGoogle, key: key, email: String.upcase(to_string(user.email)), sub: "another-google-sub"}
      )

      conn = conn |> log_in_user(user) |> connect_google()

      assert conn.assigns.current_user.id == user.id
      assert linked_google_accounts(user) == ["another-google-sub"]
    end

    test "refuses an unknown address and one of another account alike, and keeps the connection",
         %{
           conn: conn,
           key: key,
           user: user
         } do
      assert build_conn() |> google_sign_in() |> get_session(:user_token)
      unknown = unique_user_email()
      other = Ash.Seed.update!(user_fixture(), %{confirmed_at: DateTime.utc_now()})

      for email <- [unknown, to_string(other.email)] do
        put_env(
          :ash_authentication,
          :http_adapter,
          {FakeGoogle, key: key, email: email, sub: "another-google-sub"}
        )

        conn |> log_in_user(user) |> connect_google() |> assert_google_refused(user)
      end

      assert {:error, _not_found} = Core.get_user_by_email(unknown, authorize?: false)
      assert linked_google_accounts(other) == []
      assert linked_google_accounts(user) == [@stable_google_sub]
    end

    test "keeps the connection when connecting another Google account fails", %{
      conn: conn,
      key: key,
      user: user
    } do
      assert build_conn() |> google_sign_in() |> get_session(:user_token)

      # Google refuses an unconfirmed account, after the previous connection was removed.
      user = Ash.Seed.update!(user, %{confirmed_at: nil})

      put_env(
        :ash_authentication,
        :http_adapter,
        {FakeGoogle, key: key, email: to_string(user.email), sub: "another-google-sub"}
      )

      conn = capture_conn(fn -> conn |> log_in_user(user) |> connect_google() end)

      assert Phoenix.Flash.get(conn.assigns.flash, :error) == @google_password_account
      assert linked_google_accounts(user) == [@stable_google_sub]
    end

    # An account keeps its Google after a change of its address, which another account can then take.
    test "refuses a Google account connected to another account, whatever its address", %{
      conn: conn,
      user: user
    } do
      other = Ash.Seed.update!(user_fixture(), %{confirmed_at: DateTime.utc_now()})

      Ash.Seed.seed!(Core.UserIdentity, %{
        user_id: other.id,
        strategy: "google",
        uid: @stable_google_sub
      })

      conn |> log_in_user(user) |> connect_google() |> assert_google_refused(user)

      assert linked_google_accounts(user) == []
      assert linked_google_accounts(other) == [@stable_google_sub]
    end
  end

  test "a blocked account is not remembered", %{conn: conn, key: key} do
    admin = Ash.Seed.update!(admin_fixture(), %{confirmed_at: DateTime.utc_now()})
    organization = Core.get_organization!(admin.member.organization_id, authorize?: false)

    Core.update_organization_billing_plan!(organization, %{billing_plan: :no_plan}, authorize?: false)

    put_env(
      :ash_authentication,
      :http_adapter,
      {FakeGoogle, key: key, email: to_string(admin.email)}
    )

    conn = google_sign_in(conn)

    assert redirected_to(conn) =~ ~p"/abonament-wygasl"
    assert %{max_age: 0} = conn.resp_cookies["remember_me"]
  end

  test "a blocked account that signed in with Google before is told why it is blocked", %{
    conn: conn,
    key: key
  } do
    admin = Ash.Seed.update!(admin_fixture(), %{confirmed_at: DateTime.utc_now()})

    put_env(
      :ash_authentication,
      :http_adapter,
      {FakeGoogle, key: key, email: to_string(admin.email)}
    )

    # The first sign-in links the Google identity to the account.
    assert conn |> google_sign_in() |> get_session(:user_token)

    organization = Core.get_organization!(admin.member.organization_id, authorize?: false)

    Core.update_organization_billing_plan!(organization, %{billing_plan: :no_plan}, authorize?: false)

    conn = google_sign_in(build_conn())

    assert redirected_to(conn) =~ ~p"/abonament-wygasl"
    refute get_session(conn, :user_token)
  end

  test "a signed-in account linking Google of a blocked account stays signed in", %{
    conn: conn,
    key: key
  } do
    blocked = Ash.Seed.update!(admin_fixture(), %{confirmed_at: DateTime.utc_now()})

    put_env(
      :ash_authentication,
      :http_adapter,
      {FakeGoogle, key: key, email: to_string(blocked.email)}
    )

    assert build_conn() |> google_sign_in() |> get_session(:user_token)

    organization = Core.get_organization!(blocked.member.organization_id, authorize?: false)

    Core.update_organization_billing_plan!(organization, %{billing_plan: :no_plan}, authorize?: false)

    user = user_fixture()

    conn |> log_in_user(user) |> connect_google() |> assert_google_refused(user)
  end

  test "a new Google account from the sign-up page is confirmed, accepted the terms, is remembered and ends in onboarding",
       %{conn: conn, key: key} do
    email = unique_user_email()

    put_env(
      :ash_authentication,
      :http_adapter,
      {FakeGoogle, key: key, email: email}
    )

    conn = google_sign_in(conn, :registration)

    assert get_session(conn, :user_token)

    assert %{value: token, http_only: true, same_site: "Lax", max_age: max_age} =
             conn.resp_cookies["remember_me"]

    assert token != ""
    assert max_age == 30 * 24 * 60 * 60

    user = Core.get_user_by_email!(email, authorize?: false)
    assert user.confirmed_at
    assert user.terms_accepted_at
    assert user.terms_accepted_version == Firmowid.Core.Terms.version()

    # A new account has no organization yet: the callback lands on the
    # signed-in path, which sends a user without an organization to onboarding.
    assert redirected_to(conn) == "/czasosledz"
    assert redirected_to(get(recycle(conn), redirected_to(conn))) == "/organizacja"
  end

  describe "Google failures" do
    test "a callback denied by the user lands on the sign-in page with a flash and no session",
         %{conn: conn} do
      started = start_google(conn)

      %{"state" => state} =
        started |> redirected_to() |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

      conn =
        capture_conn(fn ->
          get(recycle(started), ~p"/auth/user/google/callback",
            error: "access_denied",
            state: state
          )
        end)

      assert redirected_to(conn) == ~p"/zaloguj"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               @google_failed

      refute get_session(conn, :user_token)
    end

    test "a callback with a forged state lands on the sign-in page with a flash and no session",
         %{conn: conn} do
      started = start_google(conn)

      %{"nonce" => nonce} =
        started |> redirected_to() |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

      conn =
        capture_conn(fn ->
          get(recycle(started), ~p"/auth/user/google/callback",
            code: nonce,
            state: "forged-state"
          )
        end)

      assert redirected_to(conn) == ~p"/zaloguj"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               @google_failed

      refute get_session(conn, :user_token)
    end

    test "an unverified Google email lands on the sign-in page with a flash and no session",
         %{conn: conn, key: key} do
      email = unique_user_email()

      put_env(
        :ash_authentication,
        :http_adapter,
        {FakeGoogle, key: key, email: email, email_verified: false}
      )

      conn = capture_conn(fn -> google_sign_in(conn) end)

      assert redirected_to(conn) == ~p"/zaloguj"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               @google_failed

      refute get_session(conn, :user_token)

      assert [] =
               User
               |> Ash.Query.filter(email == ^email)
               |> Ash.read!(authorize?: false)

      stable_sub = @stable_google_sub

      assert [] =
               Firmowid.Core.UserIdentity
               |> Ash.Query.filter(strategy == "google" and uid == ^stable_sub)
               |> Ash.read!(authorize?: false)
    end

    test "Google refuses an unconfirmed password account on both login screens, and the password still works",
         %{conn: conn, key: key} do
      existing = user_fixture()
      assert is_nil(existing.confirmed_at)

      put_env(
        :ash_authentication,
        :http_adapter,
        {FakeGoogle, key: key, email: to_string(existing.email)}
      )

      from_login = capture_conn(fn -> google_sign_in(conn) end)

      assert redirected_to(from_login) == ~p"/zaloguj"
      assert Phoenix.Flash.get(from_login.assigns.flash, :error) == @google_password_account
      refute get_session(from_login, :user_token)

      from_sign_up = capture_conn(fn -> google_sign_in(build_conn(), :account) end)

      assert redirected_to(from_sign_up) == ~p"/rejestracja"
      refute get_session(from_sign_up, :user_token)
      {:ok, view, _html} = from_sign_up |> recycle() |> live(~p"/rejestracja")
      assert render(view) =~ @google_password_account

      with_password =
        post(build_conn(), ~p"/auth/user/password/sign_in", %{
          "user" => %{"email" => to_string(existing.email), "password" => valid_user_password()}
        })

      assert get_session(with_password, :user_token)
      assert User.get!(existing.id, authorize?: false).hashed_password == existing.hashed_password
    end
  end

  test "return_to survives the Google round trip", %{conn: conn} do
    conn = get(conn, ~p"/ustawienia/konto")

    assert redirected_to(conn) == ~p"/zaloguj"
    assert get_session(conn, :return_to) == ~p"/ustawienia/konto"

    conn = google_sign_in(recycle(conn))

    assert redirected_to(conn) == ~p"/ustawienia/konto"
    assert get_session(conn, :user_token)
  end

  # Submits the Google button on the given page, which counts the attempt and then
  # starts the OAuth flow that sends the browser to Google.
  defp start_google(conn, page \\ :login) do
    path =
      if page == :account,
        do: ~p"/rejestracja/google",
        else: Navigation.provider_auth_path(:google, page)

    conn = post(conn, path)
    assert redirected_to(conn) == ~p"/auth/user/google"

    conn |> recycle() |> get(~p"/auth/user/google")
  end

  # Starts the sign-in from the Google button, then returns from Google with the
  # request's state, and its nonce as the code (see `FakeGoogle`).
  defp google_sign_in(conn, page \\ :login), do: conn |> start_google(page) |> return_from_google()

  # Clicks the Google button of the account settings, then returns from Google.
  defp connect_google(conn) do
    {:ok, view, _html} = live(conn, ~p"/ustawienia/konto")

    view
    |> element("button[phx-click=connect_provider][phx-value-provider=google]")
    |> render_click()

    assert_redirect(view, ~p"/auth/user/google")

    conn |> get(~p"/auth/user/google") |> return_from_google()
  end

  # The visitor is still signed in to their own account and reads why nothing was connected.
  defp assert_google_refused(conn, user) do
    assert redirected_to(conn) == ~p"/ustawienia/konto"

    {:ok, view, _html} = conn |> recycle() |> live(~p"/ustawienia/konto")
    html = render(view)
    assert html =~ @google_not_connected
    assert html =~ to_string(user.email)
  end

  defp linked_google_accounts(user) do
    user.id
    |> Core.read_user_identity_for_strategy!("google", authorize?: false)
    |> Enum.map(& &1.uid)
  end

  defp return_from_google(conn) do
    query =
      conn |> redirected_to() |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

    # The browser is sent to Google with this app's configured client and with
    # the callback registered in the Google console; a drift in either breaks
    # production sign-in even when the callback itself works.
    assert query["client_id"] == "test-client-id"

    assert String.ends_with?(query["redirect_uri"], "/auth/user/google/callback"),
           "expected redirect_uri to end in the Google callback, got: #{query["redirect_uri"]}"

    %{"state" => state, "nonce" => nonce} = query

    conn |> recycle() |> get(~p"/auth/user/google/callback", code: nonce, state: state)
  end

  # Runs a request whose failure is logged, keeping its connection for the assertions
  # and the log out of the test output.
  defp capture_conn(fun) do
    test_pid = self()
    _log = capture_log(fn -> send(test_pid, {:google_test_conn, fun.()}) end)
    assert_received {:google_test_conn, conn}
    conn
  end

  defp put_env(app, key, value) do
    previous = Application.fetch_env(app, key)
    Application.put_env(app, key, value)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(app, key, value)
        :error -> Application.delete_env(app, key)
      end
    end)
  end
end
