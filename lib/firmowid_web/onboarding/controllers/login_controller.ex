defmodule FirmowidWeb.Onboarding.Controllers.LoginController do
  @moduledoc """
  What of the sign-up flow's account screens needs a request of its own, for the session it writes.

  The account itself is made by the app's own authentication
  (`FirmowidWeb.Auth.Controllers.AuthController`). Before it, a provider's login is counted and marked
  (see `FirmowidWeb.Onboarding.Utilities.LoginIntent`), so that one that fails comes back to the
  account screen; and the password of a new account is kept aside while the code proves its address
  (see `FirmowidWeb.Auth.Plugs.PendingPassword`).
  """
  use FirmowidWeb, :controller

  alias Firmowid.Analytics
  alias FirmowidWeb.Auth.Plugs.PendingIdentity
  alias FirmowidWeb.Auth.Plugs.PendingPassword
  alias FirmowidWeb.Auth.Utilities.Navigation, as: AuthNavigation
  alias FirmowidWeb.Auth.Views.SignInCode
  alias FirmowidWeb.Infrastructure.Utilities.PosthogVisitor
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Utilities.CodeRequest
  alias FirmowidWeb.Onboarding.Utilities.LoginIntent

  @doc "Sends the visitor to the provider the route names."
  def provider(%{assigns: %{identity_provider: provider}} = conn, _params) do
    Analytics.capture_provider_auth_started(
      provider,
      %{page: :onboarding},
      PosthogVisitor.from_conn(conn)
    )

    conn |> LoginIntent.put() |> redirect(to: AuthNavigation.provider_start_path(provider))
  end

  @doc "Sends the code to the address of a new account and keeps its password for when the code comes back."
  def password(conn, %{"user" => %{"email" => email, "password" => password}})
      when is_binary(email) and is_binary(password) do
    email = String.trim(email)

    # The screen checks both before it posts.
    if CodeRequest.address?(email) and PendingPassword.long_enough?(password),
      do: send_first_code(conn, email, password),
      else: redirect(conn, to: Navigation.password_path())
  end

  def password(conn, _params), do: redirect(conn, to: Navigation.password_path())

  @doc "Sends a new code to the address a password waits for, and keeps the password as long as it."
  def password_code(conn, _params) do
    case PendingPassword.email(conn) do
      nil -> redirect(conn, to: Navigation.password_path())
      email -> send_new_code(conn, email)
    end
  end

  @doc """
  Opens the screen of the code for the address one was just sent to (see the account screen). The
  visitor chose the code there, so a password or a provider account that waited is forgotten.
  """
  def code(conn, %{"email" => email}) when is_binary(email),
    do: conn |> PendingPassword.forget() |> PendingIdentity.forget() |> open_code_screen(email, "first")

  defp send_first_code(conn, email, password) do
    case CodeRequest.send_for_password(conn, email, password, :sign_up) do
      {:ok, conn} ->
        to_code_screen(conn, email, "first")

      {:error, :limit} ->
        conn
        |> put_flash(:email, email)
        |> put_flash(:account_error, CodeRequest.too_many_codes())
        |> redirect(to: Navigation.password_path())
    end
  end

  defp send_new_code(conn, email) do
    case CodeRequest.send_code(email, :sign_up) do
      :ok ->
        conn |> PendingPassword.renew() |> to_code_screen(email, "again")

      {:error, :limit} ->
        conn
        |> put_session(SignInCode.session_key(), email)
        |> put_flash(:code_limit, "true")
        |> redirect(to: Navigation.code_path())
    end
  end

  defp to_code_screen(conn, email, sent) do
    Analytics.capture_registration_code_sent(%{flow: :account}, PosthogVisitor.from_conn(conn))

    open_code_screen(conn, email, sent)
  end

  defp open_code_screen(conn, email, sent) do
    conn
    |> put_session(SignInCode.session_key(), email)
    |> put_flash(:code_sent, sent)
    |> redirect(to: Navigation.code_path())
  end
end
