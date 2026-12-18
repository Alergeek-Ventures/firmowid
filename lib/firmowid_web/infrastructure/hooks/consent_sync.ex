defmodule FirmowidWeb.Infrastructure.Hooks.ConsentSync do
  @moduledoc """
  LiveView on-mount hook of the sign-up flow. Keeps the visitor's cookie-banner answer in
  `:visitor` (see `FirmowidWeb.Infrastructure.Utilities.PosthogVisitor`) current while the page
  stays open, so a visitor who rejects the banner after the page mounted is not captured any more.

  The banner in the root layout cannot push to the view; the `ConsentSync` hook on the flow's page
  (`FirmowidWeb.Onboarding.Components.StepPage`) forwards its answer as `consent_changed`.
  """

  import Phoenix.Component
  import Phoenix.LiveView

  alias Firmowid.Analytics
  alias Phoenix.LiveView.Socket

  @doc "Handles `consent_changed` before the view's own events."
  @spec on_mount(:default, map(), map(), Socket.t()) :: {:cont, Socket.t()}
  def on_mount(:default, _params, _session, socket),
    do: {:cont, attach_hook(socket, :consent_sync, :handle_event, &handle_event/3)}

  defp handle_event("consent_changed", %{"consent" => consent}, %{assigns: %{visitor: visitor}} = socket)
       when is_map(visitor),
       do: {:halt, assign(socket, :visitor, %{visitor | consent: Analytics.consent_status(consent)})}

  # A page of the flow that captures nothing has no visitor to keep.
  defp handle_event("consent_changed", _params, socket), do: {:halt, socket}

  defp handle_event(_event, _params, socket), do: {:cont, socket}
end
