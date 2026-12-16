defmodule FirmowidWeb.Auth.Views.LoginTest do
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias AshAuthentication.Jwt

  describe "Log in page" do
    test "shows the terms sentence and every way in from the sign-in page", %{conn: conn} do
      {:ok, lv, html} = live(conn, ~p"/zaloguj")

      assert html =~ "Logując się, akceptujesz"
      refute html =~ "Zakładając konto"
      assert has_element?(lv, ~s|a[href="/regulamin"]|)
      assert has_element?(lv, ~s|a[href="/polityka-prywatnosci"]|)
      assert has_element?(lv, "#email_option")

      assert has_element?(
               lv,
               ~s|#sign_in_code_request_form[action="/auth/user/otp/request"] input[type=email]|
             )

      assert has_element?(
               lv,
               ~s|form[action="/auth/user/google?strona=zaloguj"][method="post"] button|
             )

      assert has_element?(lv, ~s|a[href="/zaloguj-haslem"]|)
      refute has_element?(lv, "#login_form")
    end
  end

  describe "password page" do
    test "renders the password form", %{conn: conn} do
      {:ok, lv, html} = live(conn, ~p"/zaloguj-haslem")

      assert has_element?(lv, "#login_form input[type=password]")
      assert has_element?(lv, ~s|a[href="/zaloguj"]|)
      assert html =~ "Zapomniałeś hasła?"
    end

    test "returns to the password page with a flash error if there are no valid credentials", %{
      conn: conn
    } do
      {:ok, lv, _html} = live(conn, ~p"/zaloguj-haslem")

      form =
        form(lv, "#login_form", user: %{email: "test@email.com", password: valid_user_password() <> "-wrong"})

      conn = submit_form(form, conn)

      assert redirected_to(conn) == "/zaloguj-haslem"
    end
  end

  describe "signed-in visitors on guest pages" do
    @guest_paths [
      "/zaloguj",
      "/zaloguj-haslem",
      "/zaloguj-kodem",
      "/zaloguj-kodem/dowolny-token",
      "/zarejestruj",
      "/resetuj-haslo"
    ]

    test "a signed-in visitor is sent away from every guest auth route" do
      user = user_fixture()

      for path <- @guest_paths do
        assert_redirected_to_live(path, log_in_user(build_conn(), user), "/czasosledz")
      end
    end

    test "a signed-in visitor without a member is sent to onboarding from every guest auth route" do
      user =
        Firmowid.Core.register_with_password!(
          %{email: unique_user_email(), password: valid_user_password()},
          authorize?: false,
          actor: %{}
        )

      for path <- @guest_paths do
        assert_redirected_to_live(path, log_in_user(build_conn(), user), "/organizacja")
      end
    end

    # live/2 mounts the LiveView (or stops at the redirect plug/hook before mounting),
    # so the guest-route guard is exercised the way a browser hits it, not only as a
    # disconnected GET.
    defp assert_redirected_to_live(path, conn, expected) do
      assert {:error, {kind, %{to: to}}} = live(conn, path)

      assert kind in [:redirect, :live_redirect],
             "expected #{path} to redirect a signed-in visitor, got #{inspect(kind)}"

      assert to == expected,
             "expected #{path} to redirect to #{expected}, got #{to}"
    end
  end

  describe "signing in again" do
    test "after signing in again with the password from a remembered session the token is fresh and lands on the account settings",
         %{conn: conn} do
      user = Ash.Seed.update!(user_fixture(), %{confirmed_at: DateTime.utc_now()})

      {:ok, remember_me_token, _claims} =
        Jwt.token_for_user(user, %{"purpose" => "remember_me"}, purpose: :remember_me)

      conn =
        conn
        |> init_test_session(%{})
        |> put_req_cookie("remember_me", remember_me_token)
        |> post(~p"/zaloguj-ponownie")

      assert redirected_to(conn) == ~p"/zaloguj"
      assert get_session(conn, :return_to) == ~p"/ustawienia/konto"

      conn =
        post(recycle(conn), "/auth/user/password/sign_in", %{
          "user" => %{
            "email" => to_string(user.email),
            "password" => valid_user_password()
          }
        })

      assert redirected_to(conn) == ~p"/ustawienia/konto"

      {:ok, claims} = conn |> get_session(:user_token) |> Jwt.peek()
      refute Map.has_key?(claims, "remembered")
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
