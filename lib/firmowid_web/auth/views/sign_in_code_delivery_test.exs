defmodule FirmowidWeb.Auth.Views.SignInCodeDeliveryTest do
  @moduledoc "A sign-in code request whose email cannot be delivered."

  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  defmodule FailingAdapter do
    @moduledoc false
    use Swoosh.Adapter

    @impl Swoosh.Adapter
    def deliver(_email, _config), do: {:error, :delivery_failed}
  end

  test "a failing mail delivery redirects the code request with the could-not-send message", %{
    conn: conn
  } do
    original_config = Application.get_env(:firmowid, Firmowid.Mailer)

    Application.put_env(
      :firmowid,
      Firmowid.Mailer,
      Keyword.put(original_config, :adapter, FailingAdapter)
    )

    on_exit(fn -> Application.put_env(:firmowid, Firmowid.Mailer, original_config) end)

    email = unique_user_email()

    conn =
      post(conn, ~p"/auth/user/otp/request", %{"user" => %{"email" => email}})

    assert redirected_to(conn) == ~p"/zaloguj"

    assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
             "Nie udało się wysłać kodu. Sprawdź adres e-mail i spróbuj ponownie."

    # No code is on its way, so the code page's session address stays unset...
    assert get_session(conn, "sign_in_code_email") == nil

    # ...and the sign-in page reopens with the address ready to correct.
    {:ok, login, _html} = live(recycle(conn), redirected_to(conn))

    assert has_element?(
             login,
             ~s|#sign_in_code_request_form.flex input[name="user[email]"][value="#{email}"]|
           )
  end
end
