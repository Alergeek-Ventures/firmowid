defmodule FirmowidWeb.Inbox.Components.TeamPresence do
  @moduledoc "Who works today and where: beside the company's queue, on phones, and on the member's own layer."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button

  @doc """
  Who works today: a dot for the office, a ring for remote work, a grey dot
  for the others. The list stops where the queue or the first screen ends,
  whichever is lower; the rest folds into one row that unfolds in place. Until
  the page measures itself, only the people who do not work are folded.
  """
  attr :presence, :list,
    required: true,
    doc: "from `Firmowid.Timetracker.Session.team_presence/2`"

  attr :fit_to, :string,
    default: nil,
    doc: "id of the queue the list may grow along; nil fits the first screen only"

  attr :layer, :atom,
    default: nil,
    doc: "`:company` beside the company's queue, which gives the panel its look there"

  def office_panel(assigns) do
    {working, absent} = Enum.split_with(assigns.presence, &(&1.status in [:office, :remote]))
    total = length(assigns.presence)

    assigns =
      assign(assigns,
        company?: assigns.layer == :company,
        working: working,
        people: working ++ absent,
        absent_count: length(absent),
        absent_labels:
          Map.new(1..max(length(absent), 1)//1, fn n ->
            {n, ngettext("%{count} person is not working", "%{count} people are not working", n)}
          end),
        more_labels: Map.new(1..max(total, 1)//1, &{&1, gettext("Show %{count} more", count: &1)})
      )

    ~H"""
    <section
      id="inbox-presence"
      phx-hook=".PresenceFit"
      data-fit-to={@fit_to}
      data-absent-labels={JSON.encode!(@absent_labels)}
      data-more-labels={JSON.encode!(@more_labels)}
      data-collapse-label={gettext("Collapse")}
      class={[
        "flex flex-col gap-4 rounded-sm bg-white max-md:hidden",
        if(@company?, do: "p-6", else: "px-5 pt-5 pb-4")
      ]}
    >
      <div class="flex items-center justify-between gap-2 text-grey-600">
        <h2 class="role-caps">{gettext("Today at the company")}</h2>
        <span class="text-sm role-secondary">
          <span aria-hidden="true">{length(@working)}/{length(@presence)}</span>
          <span class="sr-only">
            {gettext("%{working} of %{count} working",
              working: length(@working),
              count: length(@presence)
            )}
          </span>
        </span>
      </div>
      <div class="flex flex-col gap-3">
        <ul id="inbox-presence-people" class="flex flex-col gap-3">
          <li
            :for={person <- @people}
            data-person
            data-absent={person.status not in [:office, :remote]}
            hidden={person.status not in [:office, :remote]}
            class="flex items-center gap-2.5 role-body"
          >
            <.presence_dot status={person.status} />
            <span class={[
              "min-w-0 flex-1 truncate",
              if(@company?, do: "text-grey-900", else: "text-black")
            ]}>
              {person_name(person)}
            </span>
            <span class="sr-only">{status_label(person.status)}</span>
          </li>
        </ul>
        <.button
          :if={@people != []}
          type="button"
          variant="unstyled"
          id="inbox-presence-fold"
          data-fold
          hidden={@absent_count == 0}
          aria-expanded="false"
          aria-controls="inbox-presence-people"
          class="group flex w-full cursor-pointer items-center gap-2.5 text-left text-sm text-grey-600 hover:text-grey-900"
        >
          <span data-fold-dot class="flex"><.presence_dot status={:away} /></span>
          <span data-fold-label class="min-w-0 flex-1">{Map.get(@absent_labels, @absent_count)}</span>
          <Lucideicons.chevron_down
            class="size-4 shrink-0 transition-transform group-aria-expanded:rotate-180"
            aria-hidden="true"
          />
        </.button>
      </div>
      <div class={["h-px", if(@company?, do: "bg-grey-200", else: "bg-grey-100")]}></div>
      <ul
        class={[
          "flex flex-wrap items-center gap-y-1 text-sm role-secondary",
          if(@company?, do: "gap-x-2", else: "gap-x-3")
        ]}
        aria-hidden="true"
      >
        <li :for={status <- [:office, :remote, :away]} class="flex items-center gap-1.5">
          <.presence_dot status={status} />{status_label(status)}
        </li>
      </ul>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".PresenceFit">
        // Keeps the panel within the first screen, or along the queue when that
        // is longer, folding the people that do not fit. Stacked under the queue
        // on narrow screens, it folds only the people who do not work.
        const BOTTOM_GAP = 32

        export default {
          mounted() {
            this.expanded = false
            this.onClick = (e) => {
              if (!e.target.closest("[data-fold]")) return
              const rows = [...this.el.querySelectorAll("[data-person]")]
              const shown = new Set(rows.filter((row) => !row.hidden))
              const list = this.el.querySelector("#inbox-presence-people")
              const from = list.getBoundingClientRect().height
              this.expanded = !this.expanded
              this.fit()
              this.animate(list, from, rows.filter((row) => !row.hidden && !shown.has(row)))
            }
            this.onResize = () => this.fit()
            this.el.addEventListener("click", this.onClick)
            window.addEventListener("resize", this.onResize)
            const queue = this.queue()
            if (queue && window.ResizeObserver) {
              this.observer = new ResizeObserver(() => this.fit())
              this.observer.observe(queue)
            }
            this.fit()
            // The inbox holds its columns back until the people are folded:
            // with nothing waiting, the empty state stretches along this panel
            // and would jump once the fold changed its height.
            const columns = this.columns()
            if (columns) this.js().setAttribute(columns, "data-presence-fitted", "")
          },
          updated() { this.fit() },
          destroyed() {
            window.removeEventListener("resize", this.onResize)
            this.observer?.disconnect()
          },
          queue() {
            return this.el.dataset.fitTo && document.getElementById(this.el.dataset.fitTo)
          },
          columns() {
            return this.el.closest("#inbox-columns")
          },
          // The side column's height with the people folded: the inbox's empty
          // state ends there, so unfolding the people does not stretch it.
          rememberFoldedHeight() {
            const columns = this.columns()
            if (!columns) return
            const style = `--presence-folded-height: ${this.el.closest("aside").getBoundingClientRect().height}px`
            if (columns.getAttribute("style") !== style) this.js().setAttribute(columns, "style", style)
          },
          fit() {
            const rows = [...this.el.querySelectorAll("[data-person]")]
            const fold = this.el.querySelector("[data-fold]")
            if (!fold) return
            const working = rows.filter((row) => !row.hasAttribute("data-absent")).length
            // Works out the fold as if folded, then unfolds everyone again when expanded.
            const expanded = this.expanded
            this.expanded = false
            const stacked = this.el.closest("aside").getBoundingClientRect().top >
              this.el.closest("aside").previousElementSibling.getBoundingClientRect().bottom
            this.show(rows, fold, rows.length)
            if (stacked) {
              this.show(rows, fold, working)
            } else {
              const queue = this.queue()
              const queueBottom = queue ? queue.getBoundingClientRect().bottom + window.scrollY : 0
              const limit = Math.max(window.innerHeight, queueBottom) - BOTTOM_GAP
              let visible = rows.length
              while (visible > 0 && this.el.getBoundingClientRect().bottom + window.scrollY > limit) {
                this.show(rows, fold, --visible)
              }
            }
            this.rememberFoldedHeight()
            // With nobody left to fold there is nothing to collapse either.
            this.expanded = expanded && !fold.hidden
            if (this.expanded) {
              rows.forEach((row) => { row.hidden = false })
              fold.setAttribute("aria-expanded", "true")
              fold.querySelector("[data-fold-label]").textContent = this.el.dataset.collapseLabel
              fold.querySelector("[data-fold-dot]").hidden = true
            }
          },
          // Slides the list from its old height and fades the unfolded people in.
          animate(list, from, unfolded) {
            if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return
            const to = list.getBoundingClientRect().height
            if (Math.abs(to - from) < 1) return
            const timing = { duration: 250, easing: "cubic-bezier(0.23, 1, 0.32, 1)" }
            list.animate([{ height: `${from}px`, overflow: "hidden" }, { height: `${to}px`, overflow: "hidden" }], timing)
            unfolded.forEach((row) => row.animate([{ opacity: 0 }, { opacity: 1 }], timing))
          },
          // Shows the first `visible` people and names the folded ones on the toggle.
          show(rows, fold, visible) {
            const folded = rows.slice(visible)
            rows.forEach((row, i) => { row.hidden = i >= visible })
            fold.hidden = folded.length === 0
            fold.setAttribute("aria-expanded", "false")
            if (!folded.length) return
            const onlyAbsent = folded.every((row) => row.hasAttribute("data-absent"))
            const labels = JSON.parse(this.el.dataset[onlyAbsent ? "absentLabels" : "moreLabels"])
            fold.querySelector("[data-fold-label]").textContent = labels[folded.length]
            fold.querySelector("[data-fold-dot]").hidden = !onlyAbsent
          }
        }
      </script>
    </section>
    """
  end

  @doc """
  Who works today, on phones in place of `office_panel/1` (Figma "Dziś w
  firmie (karta)"): one row with how many work and a legend of where,
  which unfolds the people in place.
  """
  attr :presence, :list,
    required: true,
    doc: "from `Firmowid.Timetracker.Session.team_presence/2`"

  def office_summary(assigns) do
    counts =
      Enum.frequencies_by(
        assigns.presence,
        &if(&1.status in [:office, :remote], do: &1.status, else: :away)
      )

    {working, absent} = Enum.split_with(assigns.presence, &(&1.status in [:office, :remote]))

    assigns =
      assign(assigns,
        people: working ++ absent,
        working: length(working),
        legend: for(status <- [:office, :remote, :away], counts[status], do: {status, counts[status]})
      )

    ~H"""
    <section id="inbox-presence-summary" class="flex flex-col gap-2 md:hidden">
      <h2 class="role-caps">
        {gettext("Today at the company")}
      </h2>
      <%!-- A card within the page's margins, as the month's tiles above it. --%>
      <div class="overflow-hidden rounded-sm bg-white">
        <.button
          type="button"
          variant="unstyled"
          id="inbox-presence-summary-toggle"
          aria-expanded="false"
          aria-controls="inbox-presence-summary-people"
          phx-click={
            JS.toggle_attribute({"hidden", ""}, to: "#inbox-presence-summary-people")
            |> JS.toggle_attribute({"aria-expanded", "true", "false"})
          }
          class="group flex w-full cursor-pointer items-center gap-3 p-4 text-left"
        >
          <span class="flex min-w-0 flex-1 flex-col gap-1">
            <span class="role-card-title">
              {ngettext(
                "%{working} of %{count} person working",
                "%{working} of %{count} people working",
                length(@presence),
                working: @working
              )}
            </span>
            <span class="flex flex-wrap gap-x-3 gap-y-1 text-sm role-secondary">
              <span :for={{status, count} <- @legend} class="flex items-center gap-1.5">
                <.presence_dot status={status} />{count} {status_label(status)}
              </span>
            </span>
          </span>
          <.figma_icon
            name="chevron_down"
            class="size-5 text-black transition-transform group-aria-expanded:rotate-180 motion-reduce:transition-none"
          />
        </.button>
        <ul
          id="inbox-presence-summary-people"
          hidden
          class="flex flex-col gap-3 border-t border-grey-100 px-4 py-3"
        >
          <li :for={person <- @people} class="flex items-center gap-2.5 role-body">
            <.presence_dot status={person.status} />
            <span class="min-w-0 flex-1 truncate text-grey-900">{person_name(person)}</span>
            <span class="sr-only">{status_label(person.status)}</span>
          </li>
        </ul>
      </div>
    </section>
    """
  end

  @doc """
  Who works today, for the member's own layer: the first five working people
  with their avatars and where they work, the rest of them behind "show more",
  and the others folded into one row of avatars that unfolds in place.

  Without a running session, the member marks on it where they work today; a
  running session shows its workplace on its own card instead.
  """
  attr :presence, :list,
    required: true,
    doc: "from `Firmowid.Timetracker.Session.team_presence/2`"

  attr :workplace, :any,
    default: nil,
    doc: "the member's `Firmowid.Timetracker.DayWorkplace` for today or nil"

  attr :markable, :boolean, default: false, doc: "whether the member marks their workplace here"

  def team_today(assigns) do
    {working, absent} = Enum.split_with(assigns.presence, &(&1.status in [:office, :remote]))
    assigns = assign(assigns, working: working, absent: absent, folded: 5)

    ~H"""
    <section id="inbox-team" class="flex flex-col gap-3.5 rounded-sm bg-white p-5">
      <div class="flex items-center justify-between gap-2">
        <h2 class="role-caps">
          {gettext("Today at the company")}
        </h2>
        <span class="role-body text-grey-700">
          {gettext("%{working} of %{count} working",
            working: length(@working),
            count: length(@presence)
          )}
        </span>
      </div>
      <div :if={@markable} class="flex flex-wrap items-center justify-between gap-x-3 gap-y-2">
        <span class="role-body text-grey-700">{gettext("You today")}</span>
        <.workplace_switch
          id="inbox-team"
          remote={@workplace && @workplace.is_remote}
          event="mark_workplace"
        />
      </div>
      <ul :if={@working != []} id="inbox-team-working" class="flex flex-col gap-3">
        <li
          :for={{person, i} <- Enum.with_index(@working)}
          data-more={i >= @folded}
          hidden={i >= @folded}
          class="flex items-center gap-2.5"
        >
          <span class="relative shrink-0">
            <.initials person={person} class="size-8 bg-teal-200 text-teal-800" />
            <span class="absolute -right-0.5 -bottom-0.5 flex rounded-full bg-white p-px">
              <.presence_dot status={person.status} />
            </span>
          </span>
          <span class="min-w-0 flex-1 truncate role-body text-black">
            {person_name(person)}
          </span>
          <span class="sr-only">{status_label(person.status)}</span>
        </li>
      </ul>
      <.button
        :if={length(@working) > @folded}
        type="button"
        variant="unstyled"
        id="inbox-team-more"
        aria-expanded="false"
        aria-controls="inbox-team-working"
        phx-click={
          JS.toggle_attribute({"hidden", ""}, to: "#inbox-team-working [data-more]")
          |> JS.toggle_attribute({"aria-expanded", "true", "false"})
        }
        class="group flex w-full cursor-pointer items-center justify-between gap-2.5 text-left text-sm text-grey-700 hover:text-grey-900"
      >
        <span class="group-aria-expanded:hidden">
          {ngettext(
            "Show %{count} more person",
            "Show %{count} more people",
            length(@working) - @folded
          )}
        </span>
        <span class="hidden group-aria-expanded:inline">{gettext("Collapse")}</span>
        <Lucideicons.chevron_down
          class="size-4 shrink-0 transition-transform group-aria-expanded:rotate-180"
          aria-hidden="true"
        />
      </.button>
      <div :if={@working != [] and @absent != []} class="h-px bg-grey-100"></div>
      <div :if={@absent != []} class="flex flex-col gap-3">
        <.button
          type="button"
          variant="unstyled"
          id="inbox-team-fold"
          aria-expanded="false"
          aria-controls="inbox-team-absent"
          phx-click={
            JS.toggle_attribute({"hidden", ""}, to: "#inbox-team-absent")
            |> JS.toggle_attribute({"aria-expanded", "true", "false"})
          }
          class="group flex w-full cursor-pointer items-center gap-2.5 text-left text-sm text-grey-700 hover:text-grey-900"
        >
          <span class="isolate flex shrink-0 items-center" aria-hidden="true">
            <.initials
              :for={{person, i} <- Enum.with_index(Enum.take(@absent, 4))}
              person={person}
              class="-mr-1.5 size-7 border-2 border-white bg-grey-200 text-grey-700"
              style={"z-index: #{5 - i}"}
            />
            <span
              :if={length(@absent) > 4}
              class="flex size-7 items-center justify-center rounded-full border-2 border-white bg-grey-100 text-caps-sm font-semibold text-grey-700"
            >
              +{length(@absent) - 4}
            </span>
          </span>
          <span class="min-w-0 flex-1">
            {ngettext(
              "%{count} person is not working",
              "%{count} people are not working",
              length(@absent)
            )}
          </span>
          <Lucideicons.chevron_down
            class="size-4 shrink-0 transition-transform group-aria-expanded:rotate-180"
            aria-hidden="true"
          />
        </.button>
        <ul id="inbox-team-absent" hidden class="flex flex-col gap-3">
          <li :for={person <- @absent} class="flex items-center gap-2.5">
            <.initials person={person} class="size-7 bg-grey-200 text-grey-700" />
            <span class="min-w-0 flex-1 truncate role-body text-grey-700">
              {person_name(person)}
            </span>
            <span class="sr-only">{status_label(person.status)}</span>
          </li>
        </ul>
      </div>
    </section>
    """
  end

  attr :person, :map, required: true
  attr :class, :any, default: nil
  attr :rest, :global

  defp initials(assigns) do
    ~H"""
    <span
      class={[
        "flex shrink-0 items-center justify-center rounded-full text-caps-sm font-semibold uppercase",
        @class
      ]}
      aria-hidden="true"
      {@rest}
    >
      {person_initials(@person)}
    </span>
    """
  end

  defp person_initials(%{name: name}) when is_binary(name) do
    name |> String.split() |> Enum.take(2) |> Enum.map_join(&String.first/1)
  end

  defp person_initials(_person), do: "?"

  @doc "Where the member works; switching it saves at once."
  attr :id, :string, required: true, doc: "id of the card the switch belongs to"
  attr :remote, :boolean, required: true, doc: "nil when nothing is chosen yet"

  attr :event, :string,
    default: "set_workplace",
    doc: "`set_workplace` for the running session, `mark_workplace` for the day's mark"

  def workplace_switch(assigns) do
    ~H"""
    <div
      role="group"
      aria-label={gettext("Workplace")}
      class="flex items-center gap-0.5 rounded-sm bg-grey-100 p-0.5"
    >
      <.button
        :for={
          {remote, label} <- [
            {false, pgettext("workplace", "In the office")},
            {true, pgettext("workplace", "Remotely")}
          ]
        }
        id={"#{@id}-#{if remote, do: "remote", else: "office"}"}
        type="button"
        variant="unstyled"
        aria-pressed={to_string(@remote == remote)}
        phx-click={@event}
        phx-value-remote={to_string(remote)}
        class={[
          "flex cursor-pointer items-center gap-1.5 rounded-xs px-2.5 py-1 text-sm font-medium transition-colors",
          if(@remote == remote,
            do: "bg-white text-black",
            else: "text-grey-600 hover:text-grey-900"
          )
        ]}
      >
        <.presence_dot status={if remote, do: :remote, else: :office} />{label}
      </.button>
    </div>
    """
  end

  attr :status, :atom, required: true

  defp presence_dot(assigns) do
    ~H"""
    <span class={["size-2 shrink-0 rounded-full", presence_dot_styles(@status)]}></span>
    """
  end

  defp presence_dot_styles(:office), do: "bg-moss-700"
  defp presence_dot_styles(:remote), do: "border-[1.5px] border-moss-700"
  defp presence_dot_styles(_absent), do: "bg-grey-300"

  defp person_name(person), do: person.name || pgettext("presence", "Unnamed member")

  @doc "Where someone works, in words."
  @spec status_label(atom()) :: String.t()
  def status_label(:office), do: pgettext("presence", "in the office")
  def status_label(:remote), do: pgettext("presence", "remotely")
  def status_label(_absent), do: pgettext("presence", "not working")
end
