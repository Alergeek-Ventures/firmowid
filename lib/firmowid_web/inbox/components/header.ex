defmodule FirmowidWeb.Inbox.Components.Header do
  @moduledoc "The top of the inbox: its title with the count of items put aside, the search and the filter."

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button

  alias FirmowidWeb.Inbox.Utilities.Navigation
  alias FirmowidWeb.Inbox.Utilities.Queue

  @doc """
  The page title: how many items wait and, after a slash, how many the company
  put aside until a day. Both are buttons that switch the page between the
  queue and the list of items put aside (`PutAsideList`): the one shown is
  dark, the other grey, and "put aside" unfolds after its count while the clock
  turns back.
  """
  attr :greeting, :string, required: true
  attr :put_aside, :integer, required: true, doc: "items put aside until a day"
  attr :showing_put_aside, :boolean, required: true
  attr :layer, :atom, default: :me, values: [:company, :me], doc: "the inbox's layer"

  def title(assigns) do
    inactive =
      if assigns.layer == :company,
        do: "text-grey-600 hover:text-grey-700",
        else: "text-grey-400 hover:text-grey-500"

    assigns =
      assign(assigns,
        # From 768px the company's title with "put aside" stays on one line (`.FitTitle`).
        fit_wide?: assigns.layer == :company and assigns.put_aside > 0,
        inactive: inactive,
        queue_inactive: "cursor-pointer " <> inactive,
        separator: if(assigns.layer == :company, do: "text-grey-600", else: "text-grey-400")
      )

    ~H"""
    <%!-- On phones the title stays on one line beside its buttons: a long one ("Wszystko
         załatwione") shrinks from 32px until it fits (`.FitTitle`),
         set on the 38px line of the phone page title. --%>
    <h1
      id="inbox-title"
      phx-hook=".FitTitle"
      data-fit-wide={@fit_wide?}
      class={[
        "flex flex-wrap items-baseline gap-x-1 page-title max-md:min-w-0 max-md:flex-nowrap max-md:items-center max-md:whitespace-nowrap",
        @fit_wide? && "md:flex-nowrap md:whitespace-nowrap"
      ]}
    >
      <.button
        id="inbox-title-queue"
        type="button"
        variant="unstyled"
        phx-click="show_queue"
        disabled={!@showing_put_aside}
        class={
          [
            "transition-colors duration-300 ease-out disabled:cursor-default motion-reduce:transition-none",
            # On phones the put-aside button shows which list is open, so the title stays grey-900.
            if(@showing_put_aside,
              do: [@queue_inactive, "max-md:text-grey-900"],
              else: "text-grey-900"
            )
          ]
        }
      >
        {@greeting}
      </.button>
      <.button
        :if={@put_aside > 0}
        id="inbox-put-aside-toggle"
        type="button"
        variant="unstyled"
        phx-click={if @showing_put_aside, do: "show_queue", else: "show_put_aside"}
        aria-pressed={to_string(@showing_put_aside)}
        aria-label={
          ngettext("Show %{count} item put aside", "Show %{count} items put aside", @put_aside)
        }
        class={[
          "flex cursor-pointer items-center transition-colors duration-300 ease-out motion-reduce:transition-none max-md:hidden",
          if(@showing_put_aside, do: "text-grey-900", else: @inactive)
        ]}
      >
        <span class={["pr-2.5", @separator]} aria-hidden="true">/</span>
        <span class="tabular-nums">{@put_aside}</span>
        <%!-- Unfolds from no width; the grid track eases between 0fr and 1fr. --%>
        <span
          data-unfold
          class={[
            "grid transition-[grid-template-columns,opacity] duration-300 ease-out motion-reduce:transition-none",
            if(@showing_put_aside,
              do: "grid-cols-[1fr] opacity-100",
              else: "grid-cols-[0fr] opacity-0"
            )
          ]}
        >
          <span class="overflow-hidden">
            <span class="block w-max pr-0.5 pl-2.5 whitespace-nowrap">
              {ngettext("put aside", "put aside", @put_aside)}
            </span>
          </span>
        </span>
        <Lucideicons.history
          class={
            [
              "ml-1 size-11 shrink-0 self-center transition-transform duration-300 ease-out motion-reduce:transition-none",
              # Scales with the title when it has to shrink: 44px beside 40px text.
              @fit_wide? && "size-[1.1em]",
              @showing_put_aside && "-rotate-360"
            ]
          }
          aria-hidden="true"
        />
      </.button>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".FitTitle">
        // Below the md breakpoint, scales the title's font down so its text
        // fits the width left beside the buttons; on wider screens it wraps,
        // except with data-fit-wide: then it shrinks until it fits the header
        // on one line, measured with "put aside" unfolded, so that both lists
        // get the same size.
        const PHONE = "(max-width: 47.99rem)"

        export default {
          mounted() {
            this.onResize = () => this.fit()
            window.addEventListener("resize", this.onResize)
            this.fit()
            // Text set in a font that is still loading measures narrower.
            document.fonts.ready.then(() => this.fit())
            // The sidebar changes the header's width without a window resize.
            this.observer = new ResizeObserver(this.onResize)
            this.observer.observe(this.el.closest("header"))
          },
          updated() { this.fit() },
          destroyed() {
            window.removeEventListener("resize", this.onResize)
            this.observer.disconnect()
          },
          fit() {
            this.el.style.removeProperty("font-size")
            if (!window.matchMedia(PHONE).matches) return this.fitWide()
            const overflow = this.el.scrollWidth / this.el.clientWidth
            if (overflow <= 1) return
            const size = parseFloat(getComputedStyle(this.el).fontSize)
            this.el.style.fontSize = `${Math.floor((size / overflow) * 10) / 10}px`
          },
          fitWide() {
            if (!("fitWide" in this.el.dataset)) return
            const room = this.el.closest("header").clientWidth
            const queue = this.el.querySelector("#inbox-title-queue")
            const toggle = this.el.querySelector("#inbox-put-aside-toggle")
            const unfold = toggle.querySelector("[data-unfold]")
            const label = unfold.querySelector(":scope > span > span")
            const gap = parseFloat(getComputedStyle(this.el).columnGap)
            const needed = () =>
              queue.offsetWidth + gap + toggle.offsetWidth - unfold.offsetWidth + label.offsetWidth
            let size = parseFloat(getComputedStyle(this.el).fontSize)
            while (needed() > room && size > 24) {
              size -= 0.5
              this.el.style.fontSize = `${size}px`
            }
          }
        }
      </script>
    </h1>
    """
  end

  @doc """
  On phones, in place of the title's "/ 2": the clock of the items put aside
  with their count on it, a 48px button that switches between the queue and their list.
  """
  attr :count, :integer, required: true
  attr :showing_put_aside, :boolean, required: true

  def put_aside_button(assigns) do
    ~H"""
    <.button
      id="inbox-put-aside-phone"
      type="button"
      variant="unstyled"
      phx-click={if @showing_put_aside, do: "show_queue", else: "show_put_aside"}
      aria-pressed={to_string(@showing_put_aside)}
      aria-label={ngettext("Show %{count} item put aside", "Show %{count} items put aside", @count)}
      class="relative flex size-12 shrink-0 cursor-pointer items-center justify-center rounded-sm text-black aria-pressed:bg-grey-200 md:hidden"
    >
      <.figma_icon name="history" class="size-6" />
      <span
        class="absolute top-1.5 left-6.5 flex h-4 min-w-4 items-center justify-center rounded-full bg-grey-200 px-1 text-caps-sm/none font-medium text-grey-700 tabular-nums"
        aria-hidden="true"
      >
        {@count}
      </span>
    </.button>
    """
  end

  @doc """
  The inbox search folded into a 32px magnifier button. Focused or holding a
  query it unfolds to 240px; emptied and left, it folds back. From 768px it
  takes only the free room, never moving anything to another line: up to 12px
  short of the title beside it, or what the row under the title has left. When
  that is under 240px the assistant's button folds to its icon to give up its
  label's room (the header's `data-search-row` and `data-search-fold`, set by
  the hook).
  """
  attr :id, :string, required: true
  attr :query, :string, required: true
  attr :placeholder, :string, required: true
  attr :layer, :atom, default: :me, values: [:company, :me], doc: "the inbox's layer"

  def folding_search(assigns) do
    assigns = assign(assigns, company?: assigns.layer == :company)

    ~H"""
    <form
      id={"#{@id}-form"}
      phx-change="search"
      phx-submit="search"
      phx-hook=".FoldingSearch"
      class={
        [
          # On phones a 48px magnifier that, open, covers the whole header band in the page's grey,
          # edge to edge, with a way out on the right.
          "group/search relative shrink transition-[width] duration-200 ease-out focus-within:w-60 has-[input:not(:placeholder-shown)]:w-60 motion-reduce:transition-none max-md:size-12 max-md:min-w-12 max-md:focus-within:absolute max-md:focus-within:inset-y-0 max-md:focus-within:-right-1 max-md:focus-within:-left-4 max-md:focus-within:z-10 max-md:focus-within:flex max-md:focus-within:size-auto max-md:focus-within:items-end max-md:focus-within:gap-1 max-md:focus-within:bg-grey-100 max-md:focus-within:pr-1 max-md:focus-within:pl-4 max-md:has-[input:not(:placeholder-shown)]:absolute max-md:has-[input:not(:placeholder-shown)]:inset-y-0 max-md:has-[input:not(:placeholder-shown)]:-right-1 max-md:has-[input:not(:placeholder-shown)]:-left-4 max-md:has-[input:not(:placeholder-shown)]:z-10 max-md:has-[input:not(:placeholder-shown)]:flex max-md:has-[input:not(:placeholder-shown)]:size-auto max-md:has-[input:not(:placeholder-shown)]:items-end max-md:has-[input:not(:placeholder-shown)]:gap-1 max-md:has-[input:not(:placeholder-shown)]:bg-grey-100 max-md:has-[input:not(:placeholder-shown)]:pr-1 max-md:has-[input:not(:placeholder-shown)]:pl-4 md:focus-within:w-(--search-width,15rem) md:has-[input:not(:placeholder-shown)]:w-(--search-width,15rem)",
          if(@company?, do: "w-7.5 min-w-7.5", else: "w-8 min-w-8")
        ]
      }
    >
      <div class="relative w-full max-md:min-w-0 max-md:flex-1">
        <FirmowidWeb.DesignSystem.Components.Fields.search_icon class={[
          "pointer-events-none absolute top-1/2 size-4 -translate-y-1/2 text-grey-900 transition-[left,width,height,color] duration-200 ease-out group-focus-within/search:left-1.5 group-focus-within/search:size-5 group-focus-within/search:text-grey-500 group-has-[input:not(:placeholder-shown)]/search:left-1.5 group-has-[input:not(:placeholder-shown)]/search:size-5 group-has-[input:not(:placeholder-shown)]/search:text-grey-500 motion-reduce:transition-none max-md:hidden",
          if(@company?, do: "left-1.75", else: "left-2")
        ]} />
        <%!-- On phones the Figma set's magnifier, 24px, a step smaller and lighter once open. --%>
        <.figma_icon
          name="search"
          class="pointer-events-none absolute top-1/2 left-3 size-6 -translate-y-1/2 text-grey-900 transition-[left,width,height,color] duration-200 ease-out group-focus-within/search:size-5 group-focus-within/search:text-grey-500 group-has-[input:not(:placeholder-shown)]/search:size-5 group-has-[input:not(:placeholder-shown)]/search:text-grey-500 motion-reduce:transition-none md:hidden"
        />
        <input
          id={@id}
          type="search"
          name="q"
          value={@query}
          placeholder={@placeholder}
          aria-label={@placeholder}
          autocomplete="off"
          phx-debounce="200"
          class={[
            "w-full cursor-pointer rounded-sm border border-transparent bg-grey-200 px-0 text-sm text-grey-700 transition-colors duration-200 not-placeholder-shown:cursor-text not-placeholder-shown:bg-grey-100 not-placeholder-shown:pr-1 not-placeholder-shown:pl-8.5 placeholder:text-transparent focus:cursor-text focus:border-teal-300 focus:bg-grey-100 focus:pr-1 focus:pl-8.5 focus:shadow-[inset_0_0_0_1px_var(--color-teal-300)] focus:ring-0 focus:outline-none focus:placeholder:text-grey-400 max-md:h-12 max-md:text-base max-md:not-placeholder-shown:bg-white max-md:not-placeholder-shown:pl-10 max-md:focus:bg-white max-md:focus:pl-10 [&::-webkit-search-cancel-button]:hidden [&:not(:focus):not(:placeholder-shown)]:border-grey-200 max-md:[&:placeholder-shown:not(:focus)]:bg-transparent [&:placeholder-shown:not(:focus):hover]:bg-grey-300",
            if(@company?, do: "h-7.5", else: "h-8")
          ]}
        />
      </div>
      <%!-- Phones only: clears the search and folds it back to the magnifier. --%>
      <.button
        type="button"
        variant="unstyled"
        data-search-close
        aria-label={gettext("Close")}
        class="hidden size-12 shrink-0 cursor-pointer items-center justify-center rounded-sm text-black max-md:group-focus-within/search:flex max-md:group-has-[input:not(:placeholder-shown)]/search:flex"
      >
        <.figma_icon name="close" class="size-6" />
      </.button>
    </form>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".FoldingSearch">
      // The close button clears the query, telling the server, and gives up the focus, which folds the
      // field. Pressing it must not take the focus first: the field would fold before the click lands.
      // From md it also measures the room the open field may take, which CSS cannot: whether the
      // buttons sit under the title depends on the title's length.
      export default {
        mounted() {
          this.header = this.el.closest("header")
          this.observer = new ResizeObserver(() => this.fit())
          this.observer.observe(this.header)
          this.observer.observe(this.el.parentElement.previousElementSibling)
          // Which buttons there are differs by layer, at times with nothing observed changing size.
          this.buttons = new MutationObserver(() => this.fit())
          this.buttons.observe(this.el.parentElement, {childList: true})
          this.fit()
          document.fonts.ready.then(() => this.fit())
          const input = this.el.querySelector("input")
          const close = () => {
            if (input.value !== "") {
              input.value = ""
              input.dispatchEvent(new Event("input", {bubbles: true}))
            }
            input.blur()
          }
          this.el.addEventListener("search:clear", () => {
            input.value = ""
            input.dispatchEvent(new Event("input", {bubbles: true}))
            input.focus()
          })
          this.el.addEventListener("pointerdown", (e) => {
            if (e.target.closest("[data-search-close]")) e.preventDefault()
          })
          this.el.addEventListener("click", (e) => {
            if (e.target.closest("[data-search-close]")) close()
          })
          input.addEventListener("keydown", (e) => {
            if (e.key === "Escape") close()
          })
          // Folding moves the buttons beside the open field: pressing one keeps the field as it is
          // until the click has landed.
          this.listeners = new AbortController()
          const pressed = (e) =>
            document.activeElement === input && !this.el.contains(e.target) && e.target.closest("a, button")
          const on = (type, fun) =>
            this.el.parentElement.addEventListener(type, fun, {capture: true, signal: this.listeners.signal})
          on("mousedown", (e) => { if (e.button === 0 && pressed(e)) e.preventDefault() })
          on("click", (e) => { if (pressed(e)) input.blur() })
        },
        destroyed() {
          this.observer.disconnect()
          this.buttons.disconnect()
          this.listeners.abort()
          // The calendar shares the header and has no search to make room for.
          this.js().removeAttribute(this.header, "data-search-row")
          this.js().removeAttribute(this.header, "data-search-fold")
        },
        fit() {
          if (!this.el.isConnected) return
          const header = this.header
          const buttons = this.el.parentElement
          const title = buttons.previousElementSibling
          const js = this.js()
          // Measured as at rest: nothing forced onto a line.
          js.removeAttribute(header, "data-search-row")
          if (!window.matchMedia("(min-width: 48rem)").matches) return

          const width = (el) => el.getBoundingClientRect().width
          const folded = parseFloat(getComputedStyle(this.el).minWidth)
          const gap = (el) => parseFloat(getComputedStyle(el).columnGap)
          const assistant = buttons.querySelector("[data-assistant-button]")
          const label = assistant?.querySelector("[data-assistant-label]")
          // With its label, however far that is folded at this moment.
          // The text is measured inside the clipping span: the grid around it reports the folded track.
          const full = (el) => width(el) + (el === assistant ? label.firstElementChild.scrollWidth - width(label) : 0)
          const others = [...buttons.children]
            .filter((el) => el !== this.el && width(el) > 0)
            .reduce((sum, el) => sum + full(el) + gap(buttons), 0)
          // 240px is the open field, 12px its distance from the title.
          const wrapped = width(title) + gap(header) + folded + others > width(header) + 0.5
          let room = width(header) - others - (wrapped ? 0 : width(title) + 12)
          const fold = assistant && room < 240
          if (fold) room += full(assistant) - folded
          if (fold) js.setAttribute(header, "data-search-fold", "")
          else js.removeAttribute(header, "data-search-fold")
          js.setAttribute(header, "data-search-row", wrapped ? "wrapped" : "inline")
          js.setAttribute(this.el, "style", "--search-width: " + Math.min(240, Math.floor(room)) + "px")
        }
      }
    </script>
    """
  end

  @doc """
  Switches the company's inbox between its items and the calendar of its dates. On phones the
  views are icons, so that the switch fits beside the title.
  """
  attr :calendar?, :boolean, required: true, doc: "whether the calendar is shown"

  def view_switch(assigns) do
    ~H"""
    <%!-- Named, so that its highlight keeps sliding while the views cross-fade (see app.css). --%>
    <%!-- The company's header is one height: the bar is 30px beside the small buttons. --%>
    <div class="flex shrink-0 items-center [view-transition-name:inbox-view-switch] max-md:mr-3 max-md:h-12 md:*:h-7.5">
      <.segment_bar id="inbox-view" label={gettext("Inbox view")}>
        <:segment patch={Navigation.inbox_path(:company)} active={!@calendar?}>
          <Lucideicons.inbox class="size-5 md:hidden" aria-hidden="true" />
          <span class="max-md:sr-only">{pgettext("inbox view", "Items")}</span>
        </:segment>
        <:segment patch={Navigation.calendar_path()} active={@calendar?}>
          <.figma_icon name="calendar" class="size-5 md:hidden" />
          <span class="max-md:sr-only">{pgettext("inbox view", "Calendar")}</span>
        </:segment>
      </.segment_bar>
    </div>
    """
  end

  @doc """
  The filter by category above the queue: any number of categories can be chosen at once and a
  second click lets one go.
  """
  attr :categories, :list, required: true, doc: "from `Queue.categories/1`"
  attr :chosen, :any, required: true

  def category_filter(assigns) do
    ~H"""
    <.toggle_bar id="inbox-categories" label={gettext("Show only")}>
      <:toggle
        :for={{category, count} <- @categories}
        chosen={category in @chosen}
        count={count}
        phx-click={JS.push("toggle_category", value: %{category: category})}
      >
        {Queue.category_label(category)}
      </:toggle>
    </.toggle_bar>
    """
  end
end
