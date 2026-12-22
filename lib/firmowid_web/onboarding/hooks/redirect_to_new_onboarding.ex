defmodule FirmowidWeb.Onboarding.Hooks.RedirectToNewOnboarding do
  @moduledoc """
  LiveView on-mount hook that sends the entries of the old sign-up to the new flow.

    * `:registration` (the old sign-up page): a visitor goes to the account screen of the flow. A visitor who
      comes to connect an AI client stays, because the new flow does not lead back to the client.
    * `:setup` (the old page that creates a company): a signed-in account with no company at all goes
      to the start of the flow, which asks whether it founds a company or joins a team, as the old page
      did: an invited employee who signed up through the login must not be led to found a second
      company of their employer. An account that has a company
      (adding another one) stays, and so does one that comes to connect an AI client or to join a team
      with a new invitation (`krok=dolacz`).
  """
  use FirmowidWeb, :verified_routes

  import Phoenix.LiveView, only: [redirect: 2]

  alias FirmowidWeb.Auth.Utilities.PendingAuthorization
  alias FirmowidWeb.Infrastructure.UserAuth
  alias FirmowidWeb.Onboarding.Navigation
  alias Phoenix.LiveView.Socket

  @doc "Redirects to the new flow when the entry is the old one."
  @spec on_mount(:registration | :setup, map(), map(), Socket.t()) ::
          {:cont, Socket.t()} | {:halt, Socket.t()}
  def on_mount(:registration, _params, session, socket) do
    if is_nil(PendingAuthorization.client(session)),
      do: {:halt, redirect(socket, to: Navigation.account_path())},
      else: {:cont, socket}
  end

  def on_mount(:setup, params, session, socket) do
    with %{} = user <- socket.assigns[:current_user],
         true <- params["krok"] != "dolacz",
         {%{member: nil}, _organizations} <- UserAuth.load_member(user, session),
         true <- is_nil(PendingAuthorization.client(session)) do
      {:halt, redirect(socket, to: Navigation.start_path())}
    else
      _stays -> {:cont, socket}
    end
  end
end
