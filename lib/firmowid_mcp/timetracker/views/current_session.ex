defmodule FirmowidMcp.Timetracker.Views.CurrentSession do
  @moduledoc """
  A card with the member's running work session, which they can end from the conversation.

  A prototype shown only on `/development/mcp`: it is not among `FirmowidMcp.Widgets`, so the
  published app does not offer it. The module therefore also describes itself to that page, as the
  modules listed there do.
  """
  use FirmowidMcp, :live_view

  import FirmowidUI.Components.Button
  import Phoenix.Component

  alias Firmowid.TimeFormatter
  alias Firmowid.Timetracker.Session
  alias FirmowidMcp.LiveSession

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
    socket = assign(socket, :work_session, nil)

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
    scope = socket.assigns.scope

    case Session.get_current!(scope: scope) do
      %Session{id: ^id} = session -> Session.stop!(session, scope: scope)
      _another_or_none -> :ok
    end

    {:noreply, load(socket)}
  end

  defp handle_interaction(_event, _params, socket), do: {:noreply, socket}

  defp load(socket) do
    session = Session.get_current!(scope: socket.assigns.scope)

    socket
    |> assign(:work_session, session)
    |> push_event("mcp:context", %{structuredContent: context(session)})
  end

  defp context(nil), do: %{running: false, title: nil, project: nil, started_at: nil}

  defp context(session),
    do: %{
      running: true,
      title: session.title,
      project: session.project.name,
      started_at: DateTime.to_iso8601(session.start_datetime)
    }

  @impl true
  def render(assigns) do
    ~H"""
    <section
      id="mcp-current-session"
      phx-hook="McpContext"
      class="p-2"
      phx-disconnected={JS.set_attribute({"inert", ""})}
      phx-connected={JS.remove_attribute("inert")}
    >
      <%!-- TODO(design-review): the inbox session panel cut down to a card. --%>
      <div class="flex flex-col gap-4 rounded-sm bg-white p-5">
        <h2 class="role-caps">{gettext("Your session")}</h2>
        <%= if @work_session do %>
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
        <% else %>
          <p class="text-sm role-secondary">{gettext("You are not tracking time now.")}</p>
        <% end %>
      </div>
    </section>
    """
  end
end
