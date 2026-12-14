defmodule FirmowidWeb.Auth.Views.LoginTest do
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  describe "Log in page" do
    test "asks for an email to send a code to, or Google, with the password a link away", %{
      conn: conn
    } do
      {:ok, lv, _html} = live(conn, ~p"/zaloguj")

      assert has_element?(
               lv,
               ~s|#sign_in_code_request_form[action="/auth/user/otp/request"] input[type=email]|
             )

      assert has_element?(lv, ~s|a[href="/auth/user/google?strona=zaloguj"]|)
      assert has_element?(lv, ~s|a[href="/zaloguj-haslem"]|)
      refute has_element?(lv, "#login_form")
    end

    test "redirects if already logged in", %{conn: conn} do
      result =
        conn
        |> log_in_user(user_fixture())
        |> live(~p"/zaloguj")
        |> follow_redirect(conn, "/czasosledz")

      assert {:ok, _conn} = result
    end
  end

  describe "password page" do
    test "renders the password form", %{conn: conn} do
      {:ok, lv, html} = live(conn, ~p"/zaloguj-haslem")

      assert has_element?(lv, "#login_form input[type=password]")
      assert has_element?(lv, "#remember-me[type=checkbox]")
      assert has_element?(lv, ~s|a[href="/zaloguj"]|)
      assert html =~ "Zapomniałeś hasła?"
    end

    test "returns to the password page with a flash error if there are no valid credentials", %{
      conn: conn
    } do
      {:ok, lv, _html} = live(conn, ~p"/zaloguj-haslem")

      form =
        form(lv, "#login_form", user: %{email: "test@email.com", password: "123456", remember_me: true})

      conn = submit_form(form, conn)

      assert redirected_to(conn) == "/zaloguj-haslem"
    end
  end

  describe "login navigation" do
    test "redirects to forgot password page when the Forgot Password button is clicked", %{
      conn: conn
    } do
      {:ok, lv, _html} = live(conn, ~p"/zaloguj-haslem")

      {:ok, conn} =
        lv
        |> element("main a", "Zapomniałeś hasła?")
        |> render_click()
        |> follow_redirect(conn, ~p"/resetuj-haslo")

      assert conn.resp_body =~ "Nie pamiętasz hasła?"
    end
  end
end
