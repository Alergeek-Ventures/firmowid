defmodule FirmowidWeb.Settings.Components.ConnectedApps do
  @moduledoc """
  The "Connected apps" section of an integration's settings page: the apps this
  person let work in a company, with the way to disconnect one.

  A page lists the connections that use its scope, so an app appears where people
  look for it; an app granted both scopes is listed on both pages. Disconnecting
  asks for confirmation in a modal, so the row's own button stays quiet.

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

  # The OAuth scopes the server issues, in the order the row names them.
  @scope_labels [{"mcp", "MCP"}, {"api", "API"}]

  @doc "Renders one row per connected app of the page's scope, or the empty state."
  @spec connected_apps(map()) :: Rendered.t()
  attr :apps, :list, required: true
  attr :scope, :atom, required: true, values: [:mcp, :api]
  attr :app_to_disconnect, :map, default: nil, doc: "The app whose confirmation modal is open."
  attr :heading_class, :string, default: nil, doc: "Matches the page's other section headings."

  def connected_apps(assigns) do
    ~H"""
    <.settings_section title={gettext("Connected apps")} heading_class={@heading_class}>
      <p class="max-w-xl text-sm/snug text-grey-600">
        {gettext(
          "Apps with access to your companies' data. Disconnecting an app ends its access at once."
        )}
      </p>

      <div :if={@apps != []} class="@container rounded-sm border border-grey-200 bg-white">
        <ul id="connected-apps" class="divide-y divide-grey-200">
          <li
            :for={app <- @apps}
            id={"connected-app-#{app.consent.id}"}
            class="flex flex-wrap items-center gap-x-3 gap-y-1 px-4 py-3 @xl:flex-nowrap @xl:gap-x-4"
          >
            <.client_logo
              app={ClientLogo.app(app.client && app.client.cimd_url)}
              class="size-8 rounded-sm p-1.5"
            />
            <div class="flex min-w-0 flex-1 flex-col gap-0.5">
              <span class="truncate text-sm font-medium text-grey-900">{app_name(app)}</span>
              <span class="flex min-w-0 items-baseline gap-1.5 text-sm/snug text-grey-600">
                <span :if={app.organization_name} class="truncate">{app.organization_name}</span>
                <span :if={app.organization_name} aria-hidden="true" class="shrink-0">·</span>
                <span class="shrink-0 rounded-sm bg-grey-100 px-1.5 font-mono text-xs text-grey-700">
                  {scope_label(app.consent.scope)}
                </span>
              </span>
            </div>
            <span class="hidden shrink-0 flex-col items-end text-xs font-medium text-grey-500 tabular-nums @xl:flex">
              <span class="whitespace-nowrap">{connected_on(app)}</span>
              <span :if={app.last_active_at} class="whitespace-nowrap">
                {last_active_on(app)}
              </span>
            </span>
            <.button
              type="button"
              variant="ghost"
              size="small"
              class="shrink-0"
              phx-click="confirm_disconnect_app"
              phx-value-id={app.consent.id}
            >
              {pgettext("connected app", "Disconnect")}
            </.button>
            <span class="basis-full text-xs font-medium text-grey-500 tabular-nums @xl:hidden">
              <span class="whitespace-nowrap">{connected_on(app)}</span>
              <span :if={app.last_active_at} class="whitespace-nowrap">
                · {last_active_on(app)}
              </span>
            </span>
          </li>
        </ul>
      </div>

      <.empty_state :if={@apps == []} size="small" title={gettext("No connected apps yet")}>
        <:icon><Lucideicons.unplug /></:icon>
        {empty_hint(@scope)}
      </.empty_state>

      <.disconnect_modal :if={@app_to_disconnect} app={@app_to_disconnect} />
    </.settings_section>
    """
  end

  @doc """
  The app's name, or a placeholder when its client no longer exists.

  Public so the settings view names the app in the toast that confirms it was
  disconnected, with the same fallback the row shows.
  """
  @spec app_name(map() | nil) :: String.t()
  def app_name(nil), do: gettext("Unknown app")
  def app_name(%{client: nil}), do: gettext("Unknown app")
  def app_name(%{client: %{client_name: name}}), do: name

  attr :app, :map, required: true

  # Rendered only while an app is chosen, so the modal opens with its content and never shows
  # the previously chosen app for a frame.
  defp disconnect_modal(assigns) do
    ~H"""
    <.modal
      id="disconnect-app-modal"
      show
      on_cancel={hide_modal("disconnect-app-modal") |> JS.push("cancel_disconnect_app")}
    >
      <:header>
        <h3 class="text-lg font-semibold text-grey-900">
          {gettext("Disconnect %{app}?", app: app_name(@app))}
        </h3>
      </:header>

      <p class="text-sm/snug text-grey-700">{disconnect_body(@app)}</p>

      <div class="mt-6 flex w-full flex-col-reverse gap-3 sm:flex-row sm:justify-end">
        <.button
          type="button"
          variant="tertiary"
          phx-click={hide_modal("disconnect-app-modal") |> JS.push("cancel_disconnect_app")}
        >
          {gettext("Cancel")}
        </.button>

        <.button
          type="button"
          variant="destructive"
          phx-click="disconnect_connected_app"
          phx-value-id={@app.consent.id}
          phx-disable-with={gettext("Disconnecting...")}
        >
          {pgettext("connected app", "Disconnect")}
        </.button>
      </div>
    </.modal>
    """
  end

  # A consent issued before the company was chosen names none.
  defp disconnect_body(%{organization_name: nil} = app) do
    gettext(
      "%{app} will lose access to your companies' data at once. To restore access, connect the app again and give consent.",
      app: app_name(app)
    )
  end

  defp disconnect_body(app) do
    gettext(
      "%{app} will lose access to %{company}'s data at once. To restore access, connect the app again and give consent.",
      app: app_name(app),
      company: app.organization_name
    )
  end

  defp connected_on(app) do
    gettext("Connected on %{date}",
      date: TimeFormatter.format_date(local_date(app.consent.granted_at))
    )
  end

  defp last_active_on(app) do
    gettext("Last active %{date}",
      date: TimeFormatter.format_date(local_date(app.last_active_at))
    )
  end

  defp scope_label(scope) do
    scope = String.split(scope)

    @scope_labels
    |> Enum.filter(fn {name, _label} -> name in scope end)
    |> Enum.map_join(", ", &elem(&1, 1))
  end

  defp empty_hint(:mcp) do
    gettext("Connect an assistant using the steps below; it will appear here.")
  end

  defp empty_hint(:api) do
    gettext("Programs you connect with your Firmowid account will appear here.")
  end
end
