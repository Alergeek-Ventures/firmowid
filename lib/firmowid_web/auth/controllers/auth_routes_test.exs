defmodule FirmowidWeb.Auth.Controllers.AuthRoutesTest do
  @moduledoc """
  The auth routes and forms other code relies on: links already sent in emails,
  the Google console redirect URI and the form actions must keep resolving, and
  the forms must stay CSRF protected.
  """

  use FirmowidWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  describe "CSRF protection on the auth forms" do
    test "posts to the auth endpoints without a CSRF token are rejected" do
      posts = [
        {"/auth/user/otp/request", %{"user" => %{"email" => "jan@example.com"}}},
        {"/auth/user/otp/sign_in", %{"user" => %{"email" => "jan@example.com", "otp" => "000000"}}},
        {"/auth/user/password/sign_in", %{"user" => %{"email" => "jan@example.com", "password" => "x"}}}
      ]

      for {path, params} <- posts do
        conn = put_private(build_conn(), :plug_skip_csrf_protection, false)

        assert_raise Plug.CSRFProtection.InvalidCSRFTokenError, fn ->
          post(conn, path, params)
        end
      end
    end

    test "the auth forms rendered on the sign-in pages contain a CSRF token" do
      forms = [
        {"/zaloguj", build_conn(), "#sign_in_code_request_form"},
        {"/zaloguj-haslem", build_conn(), "#login_form"},
        {"/zaloguj-kodem", init_test_session(build_conn(), %{"sign_in_code_email" => "jan@example.com"}),
         "#sign_in_code_form"},
        {"/zaloguj-kodem", init_test_session(build_conn(), %{"sign_in_code_email" => "jan@example.com"}),
         "#new_sign_in_code_form"}
      ]

      for {path, conn, form} <- forms do
        {:ok, lv, _html} = live(conn, path)

        assert has_element?(lv, ~s|#{form} input[name="_csrf_token"]:not([value=""])|),
               "expected #{form} on #{path} to carry a _csrf_token input"
      end
    end
  end

  describe "the CSRF token issued by each auth form is accepted" do
    # Phoenix.ConnTest.build_conn/0 skips CSRF protection, and recycle/1 (used by
    # dispatch when a conn was not recycled) builds a fresh conn that skips it too.
    # The posts below therefore recycle explicitly and only then turn protection
    # back on, so the flag survives dispatch (phoenix_recycled is already true).
    test "the code request form on the sign-in page posts to requesting a code" do
      email = unique_email()

      {page_conn, token} =
        fetch_form_token(build_conn(), "/zaloguj", "#sign_in_code_request_form")

      conn =
        post_with_csrf(page_conn, "/auth/user/otp/request", %{
          "_csrf_token" => token,
          "user" => %{"email" => email}
        })

      assert redirected_to(conn) == "/zaloguj-kodem"
    end

    test "the password form on the password page posts to signing in" do
      {page_conn, token} = fetch_form_token(build_conn(), "/zaloguj-haslem", "#login_form")

      conn =
        post_with_csrf(page_conn, "/auth/user/password/sign_in", %{
          "_csrf_token" => token,
          "user" => %{"email" => unique_email(), "password" => "wrong-password"}
        })

      assert redirected_to(conn) == "/zaloguj-haslem"
    end

    test "the code and resend forms on the code page post to their endpoints" do
      email = unique_email()

      requested = request_code(email)

      {page_conn, token} =
        fetch_form_token(recycle(requested), "/zaloguj-kodem", "#sign_in_code_form")

      conn =
        post_with_csrf(page_conn, "/auth/user/otp/sign_in", %{
          "_csrf_token" => token,
          "user" => %{"email" => email, "otp" => "000000"}
        })

      assert redirected_to(conn) == "/zaloguj-kodem"

      {page_conn, token} =
        fetch_form_token(recycle(requested), "/zaloguj-kodem", "#new_sign_in_code_form")

      conn =
        post_with_csrf(page_conn, "/auth/user/otp/request", %{
          "_csrf_token" => token,
          "user" => %{"email" => email}
        })

      assert redirected_to(conn) == "/zaloguj-kodem"
    end
  end

  # Requests a code with the token issued by the sign-in page, returning the
  # connection whose session now holds the address the code page needs.
  defp request_code(email) do
    {page_conn, token} = fetch_form_token(build_conn(), "/zaloguj", "#sign_in_code_request_form")

    conn =
      post_with_csrf(page_conn, "/auth/user/otp/request", %{
        "_csrf_token" => token,
        "user" => %{"email" => email}
      })

    assert redirected_to(conn) == "/zaloguj-kodem"
    conn
  end

  defp fetch_form_token(conn, path, selector) do
    conn = get(conn, path)

    assert conn.status == 200, "expected #{path} to render, got #{conn.status}"

    token =
      conn.resp_body
      |> LazyHTML.from_document()
      |> LazyHTML.query(~s|#{selector} input[name="_csrf_token"]|)
      |> LazyHTML.attribute("value")
      |> List.first()

    assert token not in [nil, ""],
           "expected #{selector} on #{path} to carry a _csrf_token value"

    {conn, token}
  end

  defp post_with_csrf(conn, path, params) do
    conn
    |> recycle()
    |> put_private(:plug_skip_csrf_protection, false)
    |> post(path, params)
  end

  defp unique_email, do: "jan#{System.unique_integer([:positive])}@example.com"
end
