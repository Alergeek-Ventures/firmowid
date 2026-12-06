defmodule FirmowidWeb.Settings.Components.ConnectedApps do
  @moduledoc """
  The "Connected apps" section of the AI assistants settings page: the AI clients
  this person allowed to work in a company, with the way to disconnect one.

  The logo comes from the host of the client's metadata document, exactly as on
  the consent screen, never from the client's name; the name is shown as text.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidWeb.Auth.Components.ClientLogo, only: [client_logo: 1]
  import FirmowidWeb.Settings.Components.Helpers, only: [local_date: 1, settings_section: 1]

  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Auth.Components.ClientLogo
  alias Phoenix.LiveView.Rendered

  @doc "Renders one row per connected app, or the empty state when there are none."
  @spec connected_apps(map()) :: Rendered.t()
  attr :apps, :list, required: true

  def connected_apps(assigns) do
    ~H"""
    <.settings_section title={gettext("Connected apps")}>
      <p class="max-w-xl text-sm/snug text-grey-700">
        {gettext(
          "Apps that have your permission to work with a company's data. Disconnecting an app immediately removes its access to that company's data."
        )}
      </p>
      <p :if={@apps == []} class="text-sm/snug text-grey-600">
        {gettext("You have no connected apps.")}
      </p>
      <ul
        :if={@apps != []}
        id="connected-apps"
        class="flex flex-col divide-y divide-grey-200 border-y border-grey-200"
      >
        <li
          :for={app <- @apps}
          id={"connected-app-#{app.consent.id}"}
          class="flex items-start justify-between gap-4 py-4"
        >
          <div class="flex min-w-0 items-start gap-4">
            <.client_logo
              app={ClientLogo.app(app.client && app.client.cimd_url)}
              class="size-9 rounded-md p-2"
            />
            <div class="flex min-w-0 flex-col gap-1">
              <span class="truncate text-sm font-medium text-grey-900">{app_name(app.client)}</span>
              <span :if={app.organization_name} class="text-sm/snug text-grey-700">
                {app.organization_name}
              </span>
              <span class="text-xs text-grey-500">
                <span class="whitespace-nowrap">
                  {gettext("Connected on %{date}",
                    date: TimeFormatter.format_date(local_date(app.consent.granted_at))
                  )}
                </span>
                <span :if={app.last_active_at} class="whitespace-nowrap">
                  · {gettext("Last active on %{date}",
                    date: TimeFormatter.format_date(local_date(app.last_active_at))
                  )}
                </span>
              </span>
            </div>
          </div>
          <.button
            type="button"
            variant="destructive"
            size="small"
            phx-click="disconnect_connected_app"
            phx-value-id={app.consent.id}
          >
            {pgettext("connected app", "Disconnect")}
          </.button>
        </li>
      </ul>
    </.settings_section>
    """
  end

  defp app_name(nil), do: gettext("Unknown app")
  defp app_name(%{client_name: name}), do: name
end
