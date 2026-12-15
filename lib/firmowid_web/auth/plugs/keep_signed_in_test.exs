defmodule FirmowidWeb.Auth.Plugs.KeepSignedInTest do
  @moduledoc """
  A signed-in browser stays signed in until it goes unused for the remember-me lifetime.
  """

  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias AshAuthentication.Jwt
  alias AshAuthentication.TokenResource
  alias Firmowid.Core.Token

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

  defp remember_me_token(user, issued_at) do
    {:ok, token, _claims} =
      Jwt.token_for_user(user, %{"purpose" => "remember_me", "iat" => issued_at}, purpose: :remember_me)

    token
  end
end
