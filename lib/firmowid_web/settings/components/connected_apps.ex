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
  import FirmowidWeb.DesignSystem.Components.Badge
  import FirmowidWeb.Settings.Components.Helpers, only: [local_date: 1, settings_section: 1]

  alias Firmowid.Core.LegalForm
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

  def connected_apps(assigns) do
    ~H"""
    <.settings_section title={gettext("Connected apps")}>
      <p class="max-w-xl text-sm role-secondary">
        {gettext(
          "Apps you connected, with access to your companies' data. Other people's connections are not listed here. Disconnecting an app ends its access at once."
        )}
      </p>
      <p :if={@scope == :mcp and @apps != []} class="max-w-xl text-sm role-secondary">
        {gettext(
          "An assistant set to “Read only” still reads the same data, including transfers and salaries if you have access to them, but cannot add or change anything in Firmowid. The switch works at once, also in a conversation already under way, and only for the app in its row. Every new connection, also after you disconnect an app and connect it again, starts without this limit."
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
              <span class="truncate role-card-title">{app_name(app)}</span>
              <span class="flex min-w-0 items-baseline gap-1.5 text-sm role-secondary">
                <span :if={app.organization_name} class="truncate">
                  {LegalForm.abbreviate(app.organization_name)}
                </span>
                <span :if={app.organization_name} aria-hidden="true" class="shrink-0">·</span>
                <.badge class="bg-grey-100! font-mono text-grey-700!">
                  {scope_label(app.consent.scope)}
                </.badge>
              </span>
            </div>
            <span class="hidden shrink-0 flex-col items-end text-xs role-secondary @xl:flex">
              <span class="whitespace-nowrap">{connected_on(app)}</span>
              <span :if={app.last_active_at} class="whitespace-nowrap">
                {last_active_on(app)}
              </span>
            </span>
            <%!-- Not replayed on reconnect: a page left open would save its old value again.
            TODO(design-review): now the switch stands before "Disconnect", on phones on its own
            last line; alternative: a menu of the row with both. --%>
            <.form
              :let={form}
              :if={@scope == :mcp}
              for={%{"read_only" => app.consent.read_only}}
              id={"connected-app-#{app.consent.id}-access"}
              phx-change="set_app_read_only"
              phx-auto-recover="ignore"
              class="order-last flex basis-full @xl:order-0 @xl:basis-auto"
            >
              <input type="hidden" name="consent_id" value={app.consent.id} />
              <.switch
                field={form[:read_only]}
                label={gettext("Read only")}
                color="black"
                class="text-sm"
              />
            </.form>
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
            <span class="basis-full text-xs role-secondary @xl:hidden">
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

      <p class="role-body text-grey-700">{disconnect_body(@app)}</p>
      <p :if={@app.consent.read_only} class="mt-3 role-body text-grey-700">
        {gettext(
          "The “Read only” setting goes away with the connection. Once connected again, the app can save changes until you turn the setting on again."
        )}
      </p>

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
      company: LegalForm.abbreviate(app.organization_name)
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
