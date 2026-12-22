defmodule FirmowidWeb.Auth.Controllers.AuthControllerTest do
  @moduledoc """
  Covers authentication session topics and revocation disconnects through HTTP.
  """

  use FirmowidWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias AshAuthentication.Jwt
  alias AshAuthentication.Oauth2Server.PKCE
  alias AshAuthentication.Oauth2Server.Register
  alias AshAuthentication.Plug.Helpers
  alias AshAuthentication.TokenResource
  alias Firmowid.Core
  alias Firmowid.Core.SupportAccess
  alias Firmowid.Core.Token
  alias Firmowid.Oauth2Server
  alias FirmowidWeb.Infrastructure.UserAuth
  alias Phoenix.Socket.Broadcast

  test "reset, confirmation and sign-in-code URLs never expose bearer credentials in logs" do
    level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: level) end)
    credential = "sensitive-auth-credential-probe"

    for path <- [
          "resetuj-haslo",
          "potwierdz-email",
          "zaloguj-kodem",
          "%72esetuj-haslo",
          "%70otwierdz-email",
          "%7Aaloguj-kodem"
        ] do
      logs = capture_log([level: :info], fn -> get(build_conn(), "/#{path}/#{credential}") end)
      refute logs =~ credential
    end

    assert capture_log([level: :info], fn -> get(build_conn(), "/zaloguj") end) =~ "GET /zaloguj"
  end

  test "logout revokes the session token and broadcasts its exact topic", %{conn: conn} do
    user = user_fixture()
    user = Ash.Seed.update!(user, %{confirmed_at: DateTime.utc_now()})
    {:ok, lv, _html} = live(conn, ~p"/zaloguj-haslem")

    conn =
      lv
      |> form("#login_form",
        user: %{email: user.email, password: valid_user_password()}
      )
      |> submit_form(conn)

    assert redirected_to(conn) == "/czasosledz"
    token = get_session(conn, :user_token)
    {:ok, %{"jti" => jti}} = Jwt.peek(token)
    topic = "users_sessions:#{jti}"
    assert get_session(conn, :live_socket_id) == topic
    Phoenix.PubSub.subscribe(Firmowid.PubSub, topic)

    conn = delete(conn, "/wyloguj")

    assert redirected_to(conn) == "/"
    assert TokenResource.token_revoked?(Token, token)
    assert_receive %Broadcast{topic: ^topic, event: "disconnect"}
  end

  # A second quick click on "Log out" carries the token of the session the first click ended.
  test "a sign-out with a token its session no longer knows leads home and changes nothing", %{
    conn: conn
  } do
    conn = log_in_user(conn, admin_fixture())
    token = get_session(conn, :user_token)

    stale =
      conn
      |> put_private(:plug_skip_csrf_protection, false)
      |> delete("/wyloguj", %{"_csrf_token" => "a-token-of-an-ended-session"})

    assert redirected_to(stale) == "/"
    refute TokenResource.token_revoked?(Token, token)
    refute Map.has_key?(stale.resp_cookies, "remember_me")
  end

  test "logout deletes the cookie of the onboarding draft", %{conn: conn} do
    conn = conn |> log_in_user(admin_fixture()) |> get("/rejestracja/start")
    assert conn.resp_cookies["_firmowid_onboarding"].max_age > 0

    conn = conn |> recycle() |> delete("/wyloguj")

    assert %{max_age: 0} = conn.resp_cookies["_firmowid_onboarding"]
  end

  test "logout during impersonation revokes both sessions and prevents returning", %{conn: conn} do
    {impersonated, _superuser} = impersonate_owner(conn)
    superuser_token = get_session(impersonated, "impersonator_token")
    owner_token = get_session(impersonated, :user_token)

    logged_out = delete(impersonated, "/wyloguj")

    assert redirected_to(logged_out) == "/"
    assert TokenResource.token_revoked?(Token, owner_token)
    assert TokenResource.token_revoked?(Token, superuser_token)
    assert impersonated |> delete("/admin/impersonacja") |> redirected_to() == "/zaloguj"
  end

  test "impersonated session ends when the superuser is demoted", %{conn: conn} do
    {impersonated, superuser} = impersonate_owner(conn)
    owner_token = get_session(impersonated, :user_token)
    Ash.Seed.update!(superuser, %{system_role: :user})

    conn = get(impersonated, "/fakturowanie")

    assert redirected_to(conn) == "/zaloguj"
    assert TokenResource.token_revoked?(Token, owner_token)
    assert is_nil(get_session(conn, :user_token))
  end

  test "impersonated session ends when the parked superuser token is revoked", %{conn: conn} do
    {impersonated, _superuser} = impersonate_owner(conn)
    superuser_token = get_session(impersonated, "impersonator_token")
    owner_token = get_session(impersonated, :user_token)

    assert :ok =
             TokenResource.revoke(Token, superuser_token,
               authorize?: false,
               store_all_tokens?: true
             )

    conn = get(impersonated, "/fakturowanie")

    assert redirected_to(conn) == "/zaloguj"
    assert TokenResource.token_revoked?(Token, owner_token)
    assert is_nil(get_session(conn, :user_token))
  end

  test "a dead impersonated session is not silently signed in as the superuser from its remember-me cookie",
       %{conn: conn} do
    {impersonated, superuser} = impersonate_owner(conn)
    access_id = get_session(impersonated, UserAuth.support_access_session_key())

    organization_id =
      get_session(impersonated, UserAuth.support_access_organization_session_key())

    owner_token = get_session(impersonated, :user_token)

    :ok = TokenResource.revoke(Token, owner_token)
    superuser_cookie = remember_me_token(superuser, System.os_time(:second))

    conn =
      impersonated
      |> recycle()
      |> put_req_cookie("remember_me", superuser_cookie)
      |> get("/fakturowanie")

    assert redirected_to(conn) == "/zaloguj"
    assert is_nil(conn.assigns[:current_user])

    access =
      organization_id
      |> SupportAccess.list_register(superuser)
      |> Enum.find(&(&1.id == access_id))

    assert %DateTime{} = access.ended_at
  end

  test "an open LiveView ends when the impersonator is demoted", %{conn: conn} do
    {impersonated, superuser} = impersonate_owner(conn)

    # The personal layer keeps the floating assistant, which mounts as a child
    # LiveView with the entered user's session.
    {:ok, view, html} = live(impersonated, ~p"/skrzynka?warstwa=ty")
    assert html =~ "floating-assistant-"

    Ash.Seed.update!(superuser, %{system_role: :user})

    assert {:error, {:redirect, %{to: "/zaloguj"}}} =
             render_hook(view, "search", %{"q" => ""})
  end

  test "an open organization onboarding LiveView ends when the impersonator is demoted", %{
    conn: conn
  } do
    {impersonated, superuser} = impersonate_owner(conn)
    {:ok, view, _html} = live(impersonated, ~p"/organizacja?krok=firma")
    Ash.Seed.update!(superuser, %{system_role: :user})

    assert {:error, {:redirect, %{to: "/zaloguj"}}} =
             view
             |> form("#company-form", %{nip: ""})
             |> render_change()
  end

  test "OAuth authorization does not use a demoted impersonated session", %{conn: conn} do
    {impersonated, superuser} = impersonate_owner(conn)
    redirect_uri = "https://example.com/oauth/callback"

    {:ok, client, _response} =
      Register.register(Oauth2Server, %{
        "client_name" => "Demoted impersonator regression",
        "redirect_uris" => [redirect_uri],
        "grant_types" => ["authorization_code"],
        "response_types" => ["code"],
        "token_endpoint_auth_method" => "none"
      })

    verifier = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

    query = %{
      "client_id" => client.id,
      "response_type" => "code",
      "redirect_uri" => redirect_uri,
      "code_challenge" => PKCE.challenge(verifier),
      "code_challenge_method" => "S256",
      "scope" => "mcp"
    }

    Ash.Seed.update!(superuser, %{system_role: :user})
    conn = get(impersonated, "/oauth/authorize?" <> URI.encode_query(query))

    assert redirected_to(conn) =~ ~r"\A/zaloguj\?"
  end

  test "independent token revocation broadcasts the token topic" do
    user = user_fixture()
    {:ok, token, %{"jti" => jti}} = Jwt.token_for_user(user)
    topic = "users_sessions:#{jti}"
    Phoenix.PubSub.subscribe(Firmowid.PubSub, topic)

    assert :ok = TokenResource.revoke(Token, token, store_all_tokens?: true)
    assert TokenResource.token_revoked?(Token, token)
    assert_receive %Broadcast{topic: ^topic, event: "disconnect"}
  end

  test "browser request restores the socket topic for a legacy session", %{conn: conn} do
    user = user_fixture()

    conn =
      conn
      |> init_test_session(%{})
      |> Helpers.store_in_session(user)
      |> get("/")

    {:ok, %{"jti" => jti}} = Jwt.peek(get_session(conn, :user_token))
    assert get_session(conn, :live_socket_id) == "users_sessions:#{jti}"
  end

  test "archiving keeps browser sessions, disconnects their LiveViews and sends them to onboarding",
       %{
         conn: conn
       } do
    admin = admin_fixture()
    user = user_in_org_fixture(admin.member.organization_id)

    connections =
      for _ <- 1..2 do
        session = conn |> init_test_session(%{}) |> Helpers.store_in_session(user)
        token = get_session(session, :user_token)
        {:ok, %{"jti" => jti}} = Jwt.peek(token)
        topic = "users_sessions:#{jti}"
        Phoenix.PubSub.subscribe(Firmowid.PubSub, topic)
        {session, token, topic}
      end

    archived =
      Core.archive_member!(user.member, actor: admin, tenant: admin.member.organization_id)

    for {session, token, topic} <- connections do
      refute TokenResource.token_revoked?(Token, token)
      assert_receive %Broadcast{topic: ^topic, event: "disconnect"}
      assert session |> get("/czasosledz") |> redirected_to() == "/organizacja"
    end

    Core.unarchive_member!(archived, actor: admin, tenant: admin.member.organization_id)

    for {session, _token, _topic} <- connections do
      assert session |> get("/czasosledz") |> html_response(200)
    end
  end

  describe "remember me" do
    setup do
      %{user: Ash.Seed.update!(user_fixture(), %{confirmed_at: DateTime.utc_now()})}
    end

    test "a sign-in signs the browser in again once the session is gone", %{
      conn: conn,
      user: user
    } do
      conn = sign_in(conn, user)

      assert %{value: token, http_only: true, same_site: "Lax", max_age: max_age} =
               conn.resp_cookies["remember_me"]

      assert max_age == 30 * 24 * 60 * 60

      assert {:ok, _lv, _html} =
               build_conn() |> put_req_cookie("remember_me", token) |> live(~p"/czasosledz")
    end

    for {method, path} <- [delete: "/wyloguj", post: "/zaloguj-ponownie"] do
      test "#{method} #{path} deletes and revokes the cookie", %{conn: conn, user: user} do
        conn = sign_in(conn, user)
        token = conn.resp_cookies["remember_me"].value

        conn = conn |> recycle() |> unquote(method)(unquote(path))

        assert %{max_age: 0} = conn.resp_cookies["remember_me"]
        assert TokenResource.token_revoked?(Token, token)

        assert {:error, {:redirect, %{to: "/zaloguj"}}} =
                 build_conn() |> put_req_cookie("remember_me", token) |> live(~p"/czasosledz")
      end
    end

    test "changing the password ends a remembered browser", %{conn: conn, user: user} do
      token = sign_in(conn, user).resp_cookies["remember_me"].value

      Core.change_password!(
        user,
        %{
          current_password: valid_user_password(),
          password: String.reverse(valid_user_password()),
          password_confirmation: String.reverse(valid_user_password())
        },
        actor: user
      )

      conn =
        build_conn() |> put_req_cookie("remember_me", token) |> get(~p"/czasosledz")

      assert redirected_to(conn) == "/zaloguj"
    end

    test "a password sign-in carrying the removed remember-me field still signs in", %{
      conn: conn,
      user: user
    } do
      conn =
        post(conn, "/auth/user/password/sign_in", %{
          "user" => %{
            "email" => user.email,
            "password" => valid_user_password(),
            "remember_me" => "false"
          }
        })

      assert redirected_to(conn) == "/czasosledz"

      conn = conn |> recycle() |> get(~p"/czasosledz")

      assert html_response(conn, 200)
      assert %{value: token, max_age: max_age} = conn.resp_cookies["remember_me"]
      assert max_age == 30 * 24 * 60 * 60
      assert is_binary(token)
    end

    for {method, path} <- [delete: "/wyloguj", post: "/zaloguj-ponownie"] do
      test "#{method} #{path} on the day's first visit leaves no valid token", %{
        conn: conn,
        user: user
      } do
        token = remember_me_token(user, System.os_time(:second) - 25 * 60 * 60)

        conn =
          conn
          |> put_req_cookie("remember_me", token)
          |> unquote(method)(unquote(path))

        assert %{max_age: 0} = conn.resp_cookies["remember_me"]
        assert TokenResource.token_revoked?(Token, token)

        assert remember_me_token_rows(user) == []
      end
    end
  end

  defp remember_me_token_rows(user) do
    subject = AshAuthentication.user_to_subject(user)

    [authorize?: false]
    |> Token.read!()
    |> Enum.filter(&(&1.subject == subject and &1.purpose == "remember_me"))
  end

  defp remember_me_token(user, issued_at) do
    {:ok, token, _claims} =
      Jwt.token_for_user(user, %{"purpose" => "remember_me", "iat" => issued_at}, purpose: :remember_me)

    token
  end

  defp impersonate_owner(conn) do
    superuser = Ash.Seed.update!(admin_fixture(), %{system_role: :superuser})
    owner = admin_fixture(%{plan: :przedsiebiorca})

    impersonated =
      conn
      |> init_test_session(%{})
      |> Helpers.store_in_session(superuser)
      |> post("/admin/rozliczenia/#{owner.member.organization_id}/impersonacja")

    assert redirected_to(impersonated) == "/fakturowanie"
    {impersonated, superuser}
  end

  defp sign_in(conn, user) do
    {:ok, lv, _html} = live(conn, ~p"/zaloguj-haslem")

    lv
    |> form("#login_form", user: %{email: user.email, password: valid_user_password()})
    |> submit_form(conn)
  end
end
