defmodule FirmowidWeb.Inbox.Components.SessionPanel do
  @moduledoc "The member's work session, started and stopped in place."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.Inbox.Components.TeamPresence, only: [status_label: 1, workplace_switch: 1]
  import Phoenix.Component, except: [link: 1]

  @doc """
  The member's session: the running one with a stop button and where it is
  worked from, or the last one to continue with a start button. Without any
  session yet, the way to Czasośledź. The time counts seconds live, in a
  lighter shade.

  The page renders it twice: large under the queue and compact for the side
  column. The `.SessionPlacement` hook of the inbox shows the compact one when
  the large one would not fit on the first screen.
  """
  attr :session, :any, required: true, doc: "the running `Firmowid.Timetracker.Session` or nil"

  attr :last_session, :any,
    required: true,
    doc: "the most recent `Firmowid.Timetracker.Session` or nil"

  attr :compact, :boolean, default: false

  def session_panel(assigns) do
    assigns =
      assign(
        assigns,
        :id,
        if(assigns.compact, do: "inbox-session-compact", else: "inbox-session")
      )

    ~H"""
    <section
      id={@id}
      class={[
        "relative flex-col overflow-hidden rounded-sm bg-white",
        if(@compact,
          do: "hidden gap-8 p-5 group-data-compact-session/columns:flex",
          else:
            "flex min-h-65 justify-between gap-5 p-6 group-data-compact-session/columns:hidden max-md:p-4"
        )
      ]}
    >
      <img
        :if={!@compact}
        src={~p"/images/figurine.png"}
        alt=""
        aria-hidden="true"
        class="pointer-events-none absolute -top-18 right-16.75 w-84.5 max-w-none opacity-5 select-none max-md:-right-24"
      />
      <div class="relative flex items-center justify-between gap-3">
        <h2 class="role-caps">{gettext("Your session")}</h2>
        <%!-- The compact card has no room for the badge; the switch takes its place. --%>
        <.workplace_switch :if={@compact && @session} id={@id} remote={@session.is_remote} />
        <.badge :if={!@compact && @session} class="bg-moss-100! text-moss-800!">
          <span class="size-2 rounded-full bg-moss-700" aria-hidden="true"></span>
          {pgettext("session state", "Running")}
        </.badge>
      </div>
      <div class="relative flex flex-col gap-1">
        <span
          id={if @session, do: "#{@id}-timer", else: "#{@id}-idle"}
          phx-hook={@session && "Timer"}
          data-start_time={@session && DateTime.to_iso8601(@session.start_datetime)}
          class={[
            "leading-[normal] font-semibold tracking-[-0.02em] tabular-nums",
            if(@compact, do: "text-[2.5rem]", else: "text-[4rem]"),
            if(@session, do: "text-black", else: "text-grey-400")
          ]}
        >
          <span data-timer-main>00:00</span><span data-timer-seconds class="text-grey-200">:00</span>
        </span>
        <p class="truncate text-sm role-secondary">
          <%= cond do %>
            <% @session -> %>
              {session_summary(@session)}
            <% @last_session -> %>
              {gettext("Continue: %{session}",
                session: session_summary(@last_session, with_workplace: true)
              )}
            <% true -> %>
              {gettext("You are not tracking time now.")}
          <% end %>
        </p>
      </div>
      <div class="relative flex flex-wrap items-center justify-between gap-3">
        <div class={["flex items-center gap-2", @compact && "w-full"]}>
          <.button
            :if={@session}
            type="button"
            size="small"
            variant="special"
            phx-click="stop_session"
          >
            <Lucideicons.square class="size-4" aria-hidden="true" />{pgettext("session", "Stop")}
          </.button>
          <.button
            :if={!@session && @last_session}
            type="button"
            size="small"
            variant="special"
            phx-click="start_session"
          >
            <Lucideicons.play class="size-4" aria-hidden="true" />{pgettext("session", "Start")}
          </.button>
          <.link
            kind="button"
            navigate={~p"/czasosledz"}
            size="small"
            variant="outline"
            class={[@compact && "flex-1"]}
          >
            {gettext("Open Time tracking")}
          </.link>
        </div>
        <.workplace_switch :if={!@compact && @session} id={@id} remote={@session.is_remote} />
      </div>
    </section>
    """
  end

  # A running session shows its workplace on the switch; the last one names it,
  # since Start continues there.
  defp session_summary(session, opts \\ []) do
    parts = [session.title, session.project.name]

    if opts[:with_workplace],
      do:
        Enum.join(
          parts ++ [status_label(if(session.is_remote, do: :remote, else: :office))],
          " · "
        ),
      else: Enum.join(parts, " · ")
  end
end
