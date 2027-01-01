defmodule FirmowidWeb.Inbox.Components.QueueSection do
  @moduledoc "One section of the queue: its rows, the first few until it is unfolded."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidWeb.Inbox.Components.ItemRow, only: [group_row: 1, item_row: 1]

  alias FirmowidWeb.Inbox.Utilities.Queue

  @doc """
  A section with its header and rows. A row is an item (`%{id, item, open?, fresh?, upload}`) or a
  group of them (`%{id, count, names, note, question, put_aside, rows, more, open?}`, the first `rows`
  and how many `more` one click adds) and carries all that changes in it, so opening one sends that row
  alone.
  """
  attr :section, :map,
    required: true,
    doc: "`id`, `count` of its items, the `rows` to show, how many `more` fold and whether it is `expanded?`"

  attr :folded, :integer, required: true, doc: "rows shown before the section is unfolded"
  attr :today, Date, required: true
  attr :layer, :atom, default: :me, values: [:company, :me], doc: "see `ItemRow.item_row/1`"

  def queue_section(assigns) do
    ~H"""
    <section id={"inbox-section-#{@section.id}"} class="flex flex-col gap-2">
      <.section_header section={@section.id} count={@section.count} today={@today} layer={@layer} />
      <div
        id={"inbox-section-#{@section.id}-list"}
        phx-hook=".SmoothHeight"
        data-folded={@folded}
        class="flex flex-col gap-2 overflow-hidden"
      >
        <.queue_row
          :for={row <- @section.rows}
          :key={row.id}
          row={row}
          today={@today}
          layer={@layer}
        />
        <.button
          :if={@section.more > 0}
          type="button"
          variant="unstyled"
          id={"inbox-section-#{@section.id}-toggle"}
          aria-expanded={to_string(@section.expanded?)}
          aria-controls={"inbox-section-#{@section.id}"}
          phx-click={
            if @section.expanded?,
              do:
                JS.dispatch("inbox:fold",
                  to: "#inbox-section-#{@section.id}-list",
                  detail: %{section: @section.id}
                ),
              else: "toggle_section"
          }
          phx-value-section={@section.id}
          class={unfold_styles()}
        >
          <%= if @section.expanded? do %>
            {gettext("Collapse")}<Lucideicons.chevron_up class="size-4" aria-hidden="true" />
          <% else %>
            {gettext("Show %{count} more", count: @section.more)}<Lucideicons.chevron_down
              class="size-4"
              aria-hidden="true"
            />
          <% end %>
        </.button>
      </div>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".SmoothHeight">
        // Animates a list from its old height to its new one when rows are
        // unfolded, folded, resolved or arrive live; rows that arrive fade in.
        // While the pointer is over a row whose text is cut, the row carries
        // `data-truncated`, and the text takes the place of its columns. A
        // `data-smooth` row eases there: only for a mouse, and kept through
        // updates, so that opening the row does not move its text back.
        //
        // A row put aside or decided here (`inbox:leave`, see
        // `ItemActions.leave/3`) first dissolves in place; only then is its event sent.
        // When the answer takes it off, the rows under it glide up from where
        // they were, and a folded row that takes the free place slides in
        // from the list's bottom edge. The focus moves on to the next row.
        //
        // Escape closes the open row it is pressed in.
        const FADE_MS = 200
        // Between the rows (`gap-2`).
        const GAP = 8
        const MOVE = { duration: 280, easing: "cubic-bezier(0.23, 1, 0.32, 1)" }
        const reducedMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches

        export default {
          mounted() {
            this.remember()
            // Measuring before every update would lay the whole page out each time.
            this.resizes = new ResizeObserver(() => !this.folding && this.remember())
            this.resizes.observe(this.el)
            this.observer = new MutationObserver((mutations) => this.changed(mutations))
            this.observer.observe(this.el, { childList: true })
            // Before the menu in the row takes the key, which closes only the menu.
            this.el.addEventListener("keydown", (event) => this.close(event), true)
            // A list inside a row takes its own rows off; the list around it stays out of it.
            this.el.addEventListener("inbox:leave", (event) => {
              event.stopPropagation()
              this.leave(event.target, event.detail)
            })
            this.el.addEventListener("mouseover", (event) => this.hover(event.target.closest("[data-row]")))
            this.el.addEventListener("mouseleave", () => this.hover(null))
            this.el.addEventListener("inbox:fold", (event) => this.fold(event.detail))
          },
          destroyed() {
            this.resizes.disconnect()
            this.observer.disconnect()
          },
          close(event) {
            if (event.key !== "Escape" || event.target.closest("[id$=-list]") !== this.el) return
            const row = event.target.closest("article")
            const toggle = row?.querySelector("[data-row] h3 button[aria-expanded=true]")
            if (!toggle || row.querySelector(":popover-open")) return
            toggle.focus()
            toggle.click()
          },
          remember() {
            this.height = this.el.getBoundingClientRect().height
          },
          hover(row) {
            if (row === this.hovered) return
            clearTimeout(this.pause)
            if (this.hovered) this.truncate(this.hovered, false)
            this.hovered = row
            if (!row) return
            if ("smooth" in row.dataset && !window.matchMedia("(hover: hover) and (pointer: fine)").matches) return
            // A closed row's text on its way out or back counts as cut: it does not look it
            // midway. An opened row can keep its margin for good, so it only counts its text.
            const open = row.querySelector("h3 button")?.getAttribute("aria-expanded") === "true"
            const cut =
              [...row.querySelectorAll("[data-cut]")].some((el) => el.scrollWidth > el.clientWidth) ||
              (!open && parseFloat(getComputedStyle(row.children[1]).marginRight) < 0)
            if (!cut) return
            // With reduced motion there is no transition to wait in, so the pause is here.
            if ("smooth" in row.dataset && reducedMotion()) this.pause = setTimeout(() => this.truncate(row, true), 100)
            else this.truncate(row, true)
          },
          truncate(row, on) {
            const target = "smooth" in row.dataset ? this.js() : null
            if (on) {
              target ? target.setAttribute(row, "data-truncated", "") : row.setAttribute("data-truncated", "")
            } else {
              target ? target.removeAttribute(row, "data-truncated") : row.removeAttribute("data-truncated")
            }
          },
          leave(row, { event, value }) {
            if (this.leaving) return
            const next = this.neighbour(row)
            if (reducedMotion()) return this.pushEvent(event, value, () => this.moveFocus(row, next))
            const fade = row.animate(
              [{ opacity: 1, filter: "blur(0)" }, { opacity: 0, filter: "blur(4px)" }],
              { duration: FADE_MS, easing: "ease-out", fill: "forwards" }
            )
            this.leaving = { row, sent: false }
            // A timer rather than the animation's end: a background tab pauses
            // animations, which would hold the event back.
            setTimeout(() => {
              this.leaving.sent = true
              this.pushEvent(event, value, () => {
                // The answer did not take the row off (it failed): it comes back.
                if (row.isConnected) fade.cancel()
                this.leaving = null
                this.moveFocus(row, next)
              })
            }, FADE_MS)
          },
          neighbour(row) {
            for (const side of ["nextElementSibling", "previousElementSibling"])
              if (row[side]?.matches("article")) return row[side].id
          },
          // The focused button went away with its row.
          moveFocus(row, next) {
            if (row.isConnected || document.activeElement !== document.body) return
            const target = next && document.getElementById(next)
            const toggle = (target ?? document).querySelector("article h3 button, h3 button")
            toggle?.focus({ preventScroll: true })
          },
          // The height, and where every row stands, before the answer changes the list.
          beforeUpdate() {
            if (this.leaving?.sent)
              this.tops = new Map([...this.el.children].map((el) => [el, el.getBoundingClientRect().top]))
          },
          // Folding: the rows past the folded ones fade while the list
          // shrinks to them and "Show more" rises with its edge; only then is
          // the fold sent, and the answer takes the faded rows off in place.
          fold({ section }) {
            if (this.folding) return
            const rows = [...this.el.querySelectorAll(":scope > article")]
            const extra = rows.slice(Number(this.el.dataset.folded))
            const toggle = this.el.querySelector(":scope > button")
            if (reducedMotion() || extra.length === 0 || !toggle)
              return this.pushEvent("toggle_section", { section })
            const from = this.el.getBoundingClientRect().height
            const removed = extra.reduce((sum, row) => sum + row.getBoundingClientRect().height + GAP, 0)
            const timing = { ...MOVE, fill: "forwards" }
            this.folding = [
              this.el.animate([{ height: `${from}px` }, { height: `${from - removed}px` }], timing),
              toggle.animate([{ transform: "translateY(0)" }, { transform: `translateY(-${removed}px)` }], timing),
              ...extra.map((row) => row.animate([{ opacity: 1 }, { opacity: 0 }], { duration: FADE_MS, easing: "ease-out", fill: "forwards" }))
            ]
            // A timer rather than the animation's end, as in `leave`.
            setTimeout(() => {
              this.pushEvent("toggle_section", { section }, () => this.unfold())
            }, MOVE.duration)
          },
          // Lets go of the fold's held frames once the rows are gone.
          unfold() {
            this.folding?.forEach((animation) => animation.cancel())
            this.folding = null
            this.remember()
          },
          changed(mutations) {
            const from = this.height
            this.remember()
            if (this.folding) return this.unfold()
            if (reducedMotion()) return
            if (this.tops) return this.glide(from)
            if (Math.abs(this.height - from) < 1) return
            const timing = { duration: 250, easing: "cubic-bezier(0.23, 1, 0.32, 1)" }
            this.el.animate([{ height: `${from}px` }, { height: `${this.height}px` }], timing)
            mutations
              .flatMap((mutation) => [...mutation.addedNodes])
              .filter((node) => node.nodeType === Node.ELEMENT_NODE)
              .forEach((node) => node.animate([{ opacity: 0 }, { opacity: 1 }], timing))
          },
          // FLIP: rows that stayed start where they stood and glide to their
          // new place; rows that arrived start below the list's bottom edge.
          glide(from) {
            const tops = this.tops
            this.tops = null
            if (Math.abs(this.height - from) >= 1)
              this.el.animate([{ height: `${from}px` }, { height: `${this.height}px` }], MOVE)
            for (const el of this.el.children) {
              const top = el.getBoundingClientRect().top
              const delta = tops.has(el) ? tops.get(el) - top : el.getBoundingClientRect().height
              if (Math.abs(delta) < 1) continue
              el.animate([{ transform: `translateY(${delta}px)` }, { transform: "translateY(0)" }], MOVE)
            }
          }
        }
      </script>
    </section>
    """
  end

  attr :section, :atom, required: true
  attr :count, :integer, required: true
  attr :today, Date, required: true
  attr :layer, :atom, required: true

  # Its name and how many items it has.
  defp section_header(assigns) do
    ~H"""
    <h2 class={[
      "flex h-5 items-center gap-2 text-sm font-medium",
      if(@section == :fix, do: "text-brick-700", else: "text-grey-900")
    ]}>
      {Queue.section_label(@section, @today)}
      <span class={[
        "font-normal tabular-nums",
        (@section != :fix or @layer == :company) && "text-grey-600"
      ]}>
        {@count}
      </span>
    </h2>
    """
  end

  attr :row, :map, required: true, doc: "one of the section's rows"
  attr :today, Date, required: true
  attr :layer, :atom, required: true
  attr :nested?, :boolean, default: false

  defp queue_row(%{row: %{rows: _rows}} = assigns) do
    ~H"""
    <.group_row
      id={@row.id}
      count={@row.count}
      names={@row.names}
      note={@row.note}
      question={@row.question}
      put_aside={@row.put_aside}
      today={@today}
      open?={@row.open?}
      layer={@layer}
    >
      <div
        id={"inbox-#{@row.id}-list"}
        phx-hook=".SmoothHeight"
        class={
          [
            "flex flex-col overflow-hidden",
            @layer != :company && "gap-2",
            # No line under the group's title; under its note the first row keeps one.
            @layer == :company && !@row.note && "[&>article:first-child]:border-t-0"
          ]
        }
      >
        <.queue_row
          :for={row <- @row.rows}
          :key={row.id}
          row={row}
          today={@today}
          layer={@layer}
          nested?
        />
        <.button
          :if={@row.more > 0}
          type="button"
          variant="unstyled"
          id={"inbox-#{@row.id}-more"}
          phx-click="show_more_in_group"
          class={[unfold_styles(), @layer == :company && "mb-2"]}
        >
          {gettext("Show %{count} more", count: @row.more)}<Lucideicons.chevron_down
            class="size-4"
            aria-hidden="true"
          />
        </.button>
      </div>
    </.group_row>
    """
  end

  defp queue_row(assigns) do
    ~H"""
    <.item_row
      item={@row.item}
      open?={@row.open?}
      fresh={@row.fresh?}
      upload={@row.upload}
      today={@today}
      layer={@layer}
      nested?={@nested?}
    />
    """
  end

  defp unfold_styles,
    do:
      "flex w-full cursor-pointer items-center justify-end gap-1 rounded-sm px-4 py-2 text-sm font-medium text-grey-700 transition-colors hover:bg-grey-200 hover:text-grey-900"

  @doc "Shown in place of the queue when nothing waits."
  attr :class, :any, default: nil

  def all_done(assigns) do
    ~H"""
    <%!-- On phones (Figma "Pusta skrzynka") a 222px card, its content centred: the Figma set's check,
         16px above two 20px lines, 2px apart, the first grey-900. --%>
    <.empty_state
      size="small"
      title={gettext("Nothing is waiting for your decision.")}
      class={[
        "max-md:h-55.5 max-md:flex-none max-md:justify-center max-md:gap-4 max-md:px-6 max-md:py-10 max-md:**:leading-5 max-md:[&>div:nth-child(2)>p]:text-grey-900",
        @class
      ]}
    >
      <:icon>
        <Lucideicons.circle_check_big class="text-moss-700 max-md:hidden" aria-hidden="true" />
        <.figma_icon name="circle_check" class="size-6 text-grey-900 md:hidden" />
      </:icon>
      {gettext("New items will show up here on their own.")}
    </.empty_state>
    """
  end
end
