defmodule FirmowidWeb.Auth.Plugs.KeepSignedInTest do
  @moduledoc """
  A signed-in browser stays signed in until it goes unused for the remember-me lifetime.
  """

  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias AshAuthentication.Jwt
  alias AshAuthentication.TokenResource
  alias Firmowid.Core
  alias Firmowid.Core.Token

  require Ash.Query

  @lifetime 30 * 24 * 60 * 60

  setup do
    %{user: Ash.Seed.update!(user_fixture(), %{confirmed_at: DateTime.utc_now()})}
  end

  test "a signed-in browser without the cookie gets one that signs it in again", %{
    conn: conn,
    user: user
  } do
    conn = conn |> log_in_user(user) |> get(~p"/czasosledz")

    assert %{value: token, max_age: @lifetime} = conn.resp_cookies["remember_me"]

    assert {:ok, _lv, _html} =
             build_conn() |> put_req_cookie("remember_me", token) |> live(~p"/czasosledz")
  end

  test "a cookie from today is kept", %{conn: conn, user: user} do
    token = remember_me_token(user, System.os_time(:second))

    conn =
      conn |> log_in_user(user) |> put_req_cookie("remember_me", token) |> get(~p"/czasosledz")

    refute Map.has_key?(conn.resp_cookies, "remember_me")
  end

  test "a cookie from yesterday is replaced, and the lifetime counts from this visit", %{
    conn: conn,
    user: user
  } do
    token = remember_me_token(user, System.os_time(:second) - 25 * 60 * 60)

    conn =
      conn |> log_in_user(user) |> put_req_cookie("remember_me", token) |> get(~p"/czasosledz")

    assert %{value: renewed, max_age: @lifetime} = conn.resp_cookies["remember_me"]
    assert renewed != token
    assert TokenResource.token_revoked?(Token, token)
  end

  test "a revoked cookie from today is replaced", %{conn: conn, user: user} do
    token = remember_me_token(user, System.os_time(:second))
    :ok = TokenResource.revoke(Token, token)

    conn =
      conn |> log_in_user(user) |> put_req_cookie("remember_me", token) |> get(~p"/czasosledz")

    assert %{max_age: @lifetime} = conn.resp_cookies["remember_me"]
  end

  test "a cookie with a forged signature revokes nothing", %{conn: conn, user: user} do
    other_browser = remember_me_token(user_fixture(), System.os_time(:second))
    [header, claims, _signature] = String.split(other_browser, ".")
    forged = Enum.join([header, claims, "forged"], ".")

    conn =
      conn |> log_in_user(user) |> put_req_cookie("remember_me", forged) |> get(~p"/czasosledz")

    assert %{max_age: @lifetime} = conn.resp_cookies["remember_me"]
    refute TokenResource.token_revoked?(Token, other_browser)
  end

  test "a superuser acting as a user is not remembered as that user", %{conn: conn} do
    superuser = Ash.Seed.update!(admin_fixture(), %{system_role: :superuser})
    owner = admin_fixture(%{plan: :przedsiebiorca})

    conn =
      conn
      |> log_in_user(superuser)
      |> post("/admin/rozliczenia/#{owner.member.organization_id}/impersonacja")

    conn = conn |> recycle() |> get(~p"/skrzynka")

    assert html_response(conn, 200)
    refute Map.has_key?(conn.resp_cookies, "remember_me")
  end

  test "a valid remember-me cookie signs the browser in when its session token has expired",
       %{user: user} do
    now = System.os_time(:second)
    {:ok, session_token, _claims} = Jwt.token_for_user(user, %{"exp" => now - 3600})

    conn = get_with_dead_session_token(user, session_token)

    assert html_response(conn, 200)
    assert_restored_remembered_session(conn, session_token, user)
  end

  test "a valid remember-me cookie signs the browser in when its session token has been revoked",
       %{user: user} do
    {:ok, session_token, _claims} = Jwt.token_for_user(user)
    :ok = TokenResource.revoke(Token, session_token)

    conn = get_with_dead_session_token(user, session_token)

    assert html_response(conn, 200)
    assert_restored_remembered_session(conn, session_token, user)
  end

  test "a visit after 25 hours restores the session from the cookie alone and renews it", %{
    conn: _conn,
    user: user
  } do
    token = remember_me_token(user, System.os_time(:second) - 25 * 60 * 60)

    conn =
      build_conn() |> put_req_cookie("remember_me", token) |> get(~p"/czasosledz")

    assert html_response(conn, 200)

    assert %{value: renewed, max_age: @lifetime} = conn.resp_cookies["remember_me"]
    assert renewed != token
    assert TokenResource.token_revoked?(Token, token)
  end

  test "a session token presented as the remember-me cookie does not sign the browser in", %{
    conn: _conn,
    user: user
  } do
    {:ok, session_token, _claims} = Jwt.token_for_user(user)

    conn =
      build_conn()
      |> put_req_cookie("remember_me", session_token)
      |> get(~p"/czasosledz")

    assert redirected_to(conn) == "/zaloguj"
    assert %{max_age: 0} = conn.resp_cookies["remember_me"]
  end

  test "a remember-me token in the session does not sign the browser in", %{
    conn: conn,
    user: user
  } do
    token = remember_me_token(user, System.os_time(:second))

    conn =
      conn
      |> init_test_session(%{})
      |> put_session(:user_token, token)
      |> get(~p"/czasosledz")

    assert redirected_to(conn) == "/zaloguj"
  end

  test "a browser blocked after its cookie was issued is not signed in again", %{
    conn: _conn
  } do
    admin = admin_fixture()
    token = remember_me_token(admin, System.os_time(:second) - 25 * 60 * 60)

    organization = Core.get_organization!(admin.member.organization_id, authorize?: false)

    Core.update_organization_billing_plan!(organization, %{billing_plan: :no_plan}, authorize?: false)

    conn =
      build_conn() |> put_req_cookie("remember_me", token) |> get(~p"/czasosledz")

    assert redirected_to(conn) == "/zaloguj"
    assert %{max_age: 0} = conn.resp_cookies["remember_me"]
  end

  test "impersonation leaves the superuser's remember-me cookie alone and returns it", %{
    conn: conn
  } do
    superuser = Ash.Seed.update!(admin_fixture(), %{system_role: :superuser})
    owner = admin_fixture(%{plan: :przedsiebiorca})
    stale_cookie = remember_me_token(superuser, System.os_time(:second) - 25 * 60 * 60)

    conn =
      conn
      |> put_req_cookie("remember_me", stale_cookie)
      |> post("/admin/rozliczenia/#{owner.member.organization_id}/impersonacja")

    assert redirected_to(conn) == "/fakturowanie"
    own_cookie = conn.resp_cookies["remember_me"].value
    assert own_cookie != stale_cookie

    conn = conn |> recycle() |> get(~p"/skrzynka")

    assert html_response(conn, 200)
    refute Map.has_key?(conn.resp_cookies, "remember_me")
    refute TokenResource.token_revoked?(Token, own_cookie)

    conn |> recycle() |> delete("/admin/impersonacja")

    # The superuser's own cookie, issued before entering and left alone during
    # the entry, signs a clean browser back in as the superuser.
    conn =
      build_conn()
      |> put_req_cookie("remember_me", own_cookie)
      |> get(~p"/skrzynka")

    assert html_response(conn, 200)
    {:ok, %{"sub" => subject}} = Jwt.peek(get_session(conn, :user_token))
    assert subject == AshAuthentication.user_to_subject(superuser)
    refute subject == AshAuthentication.user_to_subject(owner)

    assert {:ok, _lv, _html} = live(recycle(conn), ~p"/skrzynka")
  end

  test "a session token whose stored row is gone does not authenticate", %{
    conn: conn,
    user: user
  } do
    conn = log_in_user(conn, user)
    delete_token_row(get_session(conn, :user_token))

    conn = get(conn, ~p"/czasosledz")

    assert redirected_to(conn) == "/zaloguj"
  end

  # A request whose session token is dead but whose remember-me cookie is still
  # valid: restoring the remembered session must mint a fresh session token.
  defp get_with_dead_session_token(user, dead_session_token) do
    build_conn()
    |> init_test_session(%{})
    |> put_session(:user_token, dead_session_token)
    |> put_req_cookie("remember_me", remember_me_token(user, System.os_time(:second)))
    |> get(~p"/czasosledz")
  end

  defp assert_restored_remembered_session(conn, dead_session_token, user) do
    new_session_token = get_session(conn, :user_token)
    assert is_binary(new_session_token)
    assert new_session_token != dead_session_token

    {:ok, claims} = Jwt.peek(new_session_token)
    assert claims["remembered"] == true
    assert claims["sub"] == AshAuthentication.user_to_subject(user)

    assert {:ok, _lv, _html} = live(recycle(conn), ~p"/czasosledz")
  end

  # The expunger removes the row whole; revocation would only flip its purpose.
  defp delete_token_row(token) do
    {:ok, %{"jti" => jti}} = Jwt.peek(token)

    Token
    |> Ash.Query.filter(jti == ^jti)
    |> Ash.read!(authorize?: false)
    |> hd()
    |> Firmowid.Repo.delete!()
  end

  defp remember_me_token(user, issued_at) do
    {:ok, token, _claims} =
      Jwt.token_for_user(user, %{"purpose" => "remember_me", "iat" => issued_at}, purpose: :remember_me)

    token
  end
end
