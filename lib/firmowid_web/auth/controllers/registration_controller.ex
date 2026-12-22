defmodule FirmowidWeb.Auth.Controllers.RegistrationController do
  @moduledoc """
  The password of the old sign-up page, of a person connecting an AI client
  (`FirmowidWeb.Auth.Views.Registration`). A new address gets no account yet: the password waits in
  the browser while a code goes to the address, and the code, typed on the login page's screen of
  the code, makes the account with it (`FirmowidWeb.Auth.Plugs.PendingPassword`). The authorization
  request waits in the session and is returned to once the code signs in.
  """
  use FirmowidWeb, :controller

  alias Firmowid.Analytics
  alias FirmowidWeb.Auth.Plugs.PendingPassword
  alias FirmowidWeb.Auth.Views.SignInCode
  alias FirmowidWeb.Infrastructure.Utilities.PosthogVisitor
  alias FirmowidWeb.Onboarding.Plugs.ClientAddress
  alias FirmowidWeb.Onboarding.Utilities.AccountCheck
  alias FirmowidWeb.Onboarding.Utilities.CodeRequest

  @doc "Sends the code to a new address and keeps its password for when the code comes back."
  def create(conn, %{"user" => %{"email" => email, "password" => password}})
      when is_binary(email) and is_binary(password) do
    email = String.trim(email)

    cond do
      # The page checks both before it posts.
      not CodeRequest.address?(email) or not PendingPassword.long_enough?(password) ->
        redirect(conn, to: ~p"/zarejestruj")

      AccountCheck.registered?(email, get_session(conn, ClientAddress.session_key())) ->
        Analytics.capture_registration_submitted(
          %{outcome: :email_taken},
          PosthogVisitor.from_conn(conn)
        )

        conn
        |> put_flash(:email_error, gettext("This email is already taken."))
        |> back(email)

      true ->
        send_code(conn, email, password)
    end
  end

  def create(conn, _params), do: redirect(conn, to: ~p"/zarejestruj")

  @doc "The password strategy's registration, which would make an account without a proven address."
  def closed(conn, _params), do: send_resp(conn, :not_found, "")

  defp send_code(conn, email, password) do
    case CodeRequest.send_for_password(conn, email, password, :log_in) do
      {:ok, conn} ->
        conn
        |> put_session(SignInCode.session_key(), email)
        |> redirect(to: ~p"/zaloguj-kodem")

      {:error, :limit} ->
        conn
        |> put_flash(
          :error,
          gettext("Too many codes were requested for this address. Try again in a few minutes.")
        )
        |> back(email)
    end
  end

  defp back(conn, email), do: conn |> put_flash(:email, email) |> redirect(to: ~p"/zarejestruj")
end
