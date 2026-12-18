defmodule FirmowidWeb.Onboarding.Controllers.LoginController do
  @moduledoc """
  Where a login of the sign-up flow leaves the flow: to Google, to the password sign-in or to
  the registration with a password. Each first marks the visitor's session (see
  `FirmowidWeb.Onboarding.Utilities.LoginIntent`) with the draft their own cookie opens, so the
  callback of the app's existing authentication knows the login belongs to the flow. A visitor
  without a draft has nothing to carry, and goes back to the start.
  """
  use FirmowidWeb, :controller

  alias Firmowid.Analytics
  alias Firmowid.Core
  alias FirmowidWeb.Infrastructure.Plugs.OnboardingDraftSession
  alias FirmowidWeb.Infrastructure.Utilities.PosthogVisitor
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Utilities.LoginIntent
  alias FirmowidWeb.Onboarding.Utilities.TeamInvite

  @doc "Sends the visitor to Google; the company is founded when they return."
  def google(conn, _params), do: conn |> count_google(:onboarding) |> leave(nil, ~p"/auth/user/google")

  @doc "Sends a visitor in the middle of the steps to Google; the draft is tied to the account when they return."
  def google_in_steps(conn, params), do: conn |> count_google(:onboarding) |> leave(from(params), ~p"/auth/user/google")

  @doc "Sends a visitor in the middle of the steps to the password sign-in of an account they have."
  def password_in_steps(conn, params), do: leave(conn, from(params), ~p"/zaloguj-haslem")

  @doc """
  The way out of the login of the steps for a visitor who only wants their own account: the ordinary login,
  with no mark of the flow left in the session, so nothing is founded or tied to the account. The draft stays
  in the browser, as it was.
  """
  def plain_login(conn, _params), do: conn |> LoginIntent.delete() |> redirect(to: ~p"/zaloguj")

  @doc "Sends a person joining a team to Google; they join when they return."
  def team_google(conn, params),
    do: conn |> count_google(:onboarding_team) |> leave_to_join(params["kod"], ~p"/auth/user/google")

  @doc "Sends a person joining a team to the password sign-in of their account."
  def team_password(conn, params), do: leave_to_join(conn, params["kod"], ~p"/zaloguj-haslem")

  @doc """
  Hands the password form of `Ustaw hasło` over to the app's own registration. A 307 keeps the
  method and the body, so the registration receives the form as if it were posted to it.
  """
  def register(conn, _params) do
    case draft(conn) do
      nil ->
        redirect(conn, to: Navigation.start_path())

      draft ->
        conn
        |> LoginIntent.put(draft.id)
        |> put_status(307)
        |> redirect(to: ~p"/auth/user/password/register")
    end
  end

  # An invitation that is no longer valid has nothing to join: the team screen, given its code,
  # says so.
  defp leave_to_join(conn, code, path) do
    code = String.trim(code || "")

    case TeamInvite.find(code) do
      nil when code != "" -> redirect(conn, to: Navigation.team_path(code))
      nil -> redirect(conn, to: Navigation.team_path())
      _invite -> conn |> LoginIntent.put_join(code) |> redirect(to: path)
    end
  end

  defp leave(conn, from, path) do
    case draft(conn) do
      nil ->
        redirect(conn, to: Navigation.start_path())

      draft ->
        conn |> LoginIntent.put(draft.id, Navigation.from_param(from)) |> redirect(to: path)
    end
  end

  defp from(params), do: Navigation.from_step(params["z"])

  # As the app's own Google buttons are counted (see `FirmowidWeb.Auth.Controllers.AuthController.start_google/2`).
  defp count_google(conn, page) do
    Analytics.capture_google_auth_started(%{page: page}, PosthogVisitor.from_conn(conn))
    conn
  end

  defp draft(conn) do
    case get_session(conn, OnboardingDraftSession.session_key()) do
      nil -> nil
      token -> Core.get_onboarding_draft!(token)
    end
  end
end
