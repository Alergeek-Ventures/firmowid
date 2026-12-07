defmodule FirmowidWeb.Infrastructure.Hooks.SessionRecording do
  @moduledoc """
  LiveView on_mount hook. Marks a page as one PostHog may record.

  Only the `:with_org` session renders the application for a signed-in organization
  member, so only it sets `:session_recording?`. The browser still needs the analytics
  switch and the visitor's consent, and the flag stays false for a superuser, an
  impersonated session, and every page of the public, registration, sign-in,
  confirmation and admin sessions.
  """

  import Phoenix.Component, only: [assign: 3]

  alias Firmowid.Analytics
  alias Firmowid.Core
  alias FirmowidWeb.Infrastructure.UserAuth

  @doc "Sets `:session_recording?` from the acting user, after RequireOrganization loaded it."
  def on_mount(:default, _params, _session, socket) do
    allowed? = recording_allowed?(socket.assigns[:current_user])
    {:cont, assign(socket, :session_recording?, allowed?)}
  end

  defp recording_allowed?(%{member: %{organization_id: organization_id}} = user) when not is_nil(organization_id) do
    Analytics.location_and_recordings?() and not UserAuth.superuser?(user) and
      is_nil(Core.impersonator_id(user))
  end

  defp recording_allowed?(_user), do: false
end
