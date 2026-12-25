defmodule FirmowidMcp.Timetracker.Views.CurrentSession do
  @moduledoc """
  A card with the member's running work session, which they can end from the conversation.

  A prototype shown only on `/development/mcp`: it is not among `FirmowidMcp.Widgets`, so the
  published app does not offer it. The module therefore also describes itself to that page, as the
  modules listed there do.
  """
  use FirmowidMcp, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core
  alias Firmowid.TimeFormatter
  alias Firmowid.Timetracker.Session
  alias FirmowidMcp.LiveSession
  alias FirmowidWeb.Settings.Components.ConnectedApps
  alias FirmowidWeb.Timetracker.Utilities.Navigation, as: TimetrackerNavigation

  @doc "Returns the read-only tool whose result the card would accompany."
  @spec tool_name() :: String.t()
  def tool_name, do: "get_current_session"

  @doc "Returns the resource identifier the card's session is signed for."
  @spec resource_uri() :: String.t()
  def resource_uri, do: "ui://firmowid/timetracker/current-session.html"

  @doc "Returns the card's LiveView."
  @spec live_view() :: module()
  def live_view, do: __MODULE__

  @impl true
  def mount(_params, session, socket) do
    socket = assign(socket, work_session: nil, finished_session: nil, refusal: nil)

    LiveSession.mount(session, socket, __MODULE__,
      on_mount: &load/1,
      on_expire: &assign(&1, :work_session, nil)
    )
  end

  @impl true
  def handle_event(event, params, socket) do
    LiveSession.handle_event(event, params, socket, &handle_interaction/3)
  end

  # The card may be older than the running session: one it does not show is only shown.
  defp handle_interaction("stop_session", _params, %{assigns: %{work_session: %Session{id: id}}} = socket) do
    case Session.get_current!(scope: socket.assigns.scope) do
      %Session{id: ^id} = session -> {:noreply, stop(socket, session)}
      _another_or_none -> {:noreply, load(socket)}
    end
  end

  defp handle_interaction(_event, _params, socket), do: {:noreply, socket}

  # The card's tool only reads, so the card also opens for an app that its person set to read only.
  defp stop(%{assigns: %{scope: scope, oauth_connection: {organization_id, client_id}}} = socket, session) do
    case Core.read_only_connection(scope.actor, organization_id, client_id) do
      nil ->
        finished = Session.stop!(session, scope: scope, load: [:duration, :project])
        socket |> assign(:finished_session, finished) |> load()

      app ->
        message =
          gettext(
            "Your session is still running: in Firmowid, %{app} is set to “Read only”. Turn that off in the settings (Integrations → AI assistants), then stop the session again.",
            app: ConnectedApps.app_name(app)
          )

        assign(socket, :refusal, message)
    end
  end

  defp load(socket) do
    session = Session.get_current!(scope: socket.assigns.scope)

    socket
    |> assign(work_session: session, refusal: nil)
    # Without a running session there is nothing left to stop. The card then ends its connection, so
    # that no reconnect or expiry replaces what it says.
    |> push_event("mcp:context", %{structuredContent: context(session), final: is_nil(session)})
  end

  defp context(nil), do: %{running: false, title: nil, project: nil, started_at: nil}

  defp context(session),
    do: %{
      running: true,
      title: session.title,
      project: session.project.name,
      started_at: DateTime.to_iso8601(session.start_datetime)
    }

  defp time_tracker_url, do: FirmowidMcp.endpoint().url() <> TimetrackerNavigation.index_path()

  # Only the Stop button needs the connection, so without it a disconnected card is not inert and the
  # link of an expired one keeps working.
  @impl true
  def render(assigns) do
    ~H"""
    <section
      id="mcp-current-session"
      phx-hook="McpContext"
      data-keep-expired
      phx-disconnected={@work_session && JS.set_attribute({"inert", ""})}
      phx-connected={JS.remove_attribute("inert")}
    >
      <%!-- TODO(design-review): the inbox session panel cut down to a card that fills its frame. --%>
      <div class="flex flex-col gap-4 bg-white p-5">
        <h2 class="role-caps">
          {if @finished_session && !@work_session,
            do: gettext("Session finished"),
            else: gettext("Your session")}
        </h2>
        <%= cond do %>
          <% @work_session -> %>
            <div class="flex flex-wrap items-end justify-between gap-4">
              <div class="min-w-0 space-y-1">
                <p
                  id={"mcp-session-timer-#{@work_session.id}"}
                  phx-hook="Timer"
                  data-start_time={DateTime.to_iso8601(@work_session.start_datetime)}
                  class="role-figure-main"
                >
                  {TimeFormatter.format_timer(@work_session.duration, :with_seconds)}
                </p>
                <p class="text-sm role-secondary wrap-break-word">
                  {@work_session.title} · {@work_session.project.name}
                </p>
              </div>
              <.button
                type="button"
                size="small"
                variant="special"
                phx-click="stop_session"
                disabled={!@connected?}
              >
                <Lucideicons.square class="size-4" aria-hidden="true" />{pgettext("session", "Stop")}
              </.button>
            </div>
            <p :if={@refusal} role="alert" class="text-sm text-brick-600">{@refusal}</p>
          <% @finished_session -> %>
            <div role="status" class="min-w-0 space-y-1">
              <p class="role-figure-main">
                {TimeFormatter.format_duration(@finished_session.duration)}
              </p>
              <p class="text-sm role-secondary wrap-break-word">
                {@finished_session.title} · {@finished_session.project.name}
              </p>
            </div>
          <% @status == :expired -> %>
            <div class="flex flex-wrap items-center justify-between gap-4">
              <p role="status" class="min-w-0 text-sm role-secondary">
                {gettext("This card is no longer active. Your session may still be running.")}
              </p>
              <.link
                kind="button"
                variant="outline"
                size="small"
                external={time_tracker_url()}
                target="_blank"
                rel="noopener noreferrer"
              >
                {gettext("Open the time tracker")}
              </.link>
            </div>
          <% true -> %>
            <p class="text-sm role-secondary">{gettext("You are not tracking time now.")}</p>
        <% end %>
      </div>
    </section>
    """
  end
end
