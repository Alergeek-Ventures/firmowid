defmodule FirmowidWeb.Auth.Plugs.KeepSignedIn do
  @moduledoc """
  Keeps a signed-in browser signed in until it has gone unused for the remember-me
  lifetime (see the User `:remember_browser` action).

  The session cookie ends with the browser and its token after two weeks; the
  remember-me cookie signs the browser in again (`:sign_in_with_remember_me`). On the
  first request of each day it gets a new cookie, so the lifetime counts from the last
  visit, and the token it replaces is revoked. A browser without one, such as one
  signed in before every sign-in was remembered, gets one the same way. A superuser
  acting as a user is never remembered as that user.

  Install after the session's user and impersonation are loaded.
  """

  @behaviour Plug

  import Plug.Conn, only: [fetch_cookies: 1]

  alias AshAuthentication.Jwt
  alias AshAuthentication.TokenResource
  alias Firmowid.Core
  alias Firmowid.Core.Token
  alias Firmowid.Core.User
  alias FirmowidWeb.Auth.Controllers.AuthController

  @cookie_name "remember_me"
  @renewal_interval_seconds 24 * 60 * 60

  @doc false
  @impl true
  @spec init(keyword()) :: keyword()
  def init(opts), do: opts

  @doc "Replaces the remember-me cookie of a signed-in browser once a day."
  @impl true
  @spec call(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  def call(%Plug.Conn{assigns: %{current_user: %User{} = user}} = conn, _opts) do
    conn = fetch_cookies(conn)
    current = verified(conn.req_cookies[@cookie_name])

    cond do
      Core.impersonator_id(user) -> conn
      recent?(current, user) -> conn
      true -> renew(conn, user, current)
    end
  end

  def call(conn, _opts), do: conn

  # Only a cookie this application signed, still valid and not revoked, is trusted, kept or
  # revoked; any other one is replaced as if there were none.
  defp verified(nil), do: nil

  defp verified(token) do
    case Jwt.verify(token, User) do
      {:ok, %{"purpose" => "remember_me"} = claims, _resource} -> {token, claims}
      _invalid -> nil
    end
  end

  # A cookie of another account is replaced too.
  defp recent?(nil, _user), do: false

  defp recent?({_token, %{"sub" => subject, "iat" => issued_at}}, user) do
    Jwt.subject_matches_record?(subject, user) and
      System.os_time(:second) - issued_at < @renewal_interval_seconds
  end

  defp renew(conn, user, current) do
    remembered =
      User.remember_browser!(user.id, context: %{private: %{ash_authentication?: true}})

    :ok = revoke(current)

    AuthController.put_remember_me_cookie(
      conn,
      to_string(remembered.__metadata__.remember_me.cookie_name),
      remembered.__metadata__.remember_me
    )
  end

  defp revoke(nil), do: :ok
  defp revoke({token, _claims}), do: TokenResource.revoke(Token, token)
end
