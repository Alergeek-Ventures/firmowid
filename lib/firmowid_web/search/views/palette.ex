defmodule FirmowidWeb.Search.Views.Palette do
  @moduledoc """
  The search shared by the whole app: a window over the page, opened with ⌘K (Ctrl K), by the
  search buttons of the lists or from the menu.

  The bar at its top narrows the results to chosen kinds of records as the inbox narrows its queue
  to categories: any number at once, and none chosen means all of them. A list's button opens the
  window with the list's own kinds chosen, the shortcut with none.

  Rendered sticky in the app layout, it outlives navigation, so opened again it still shows the last
  phrase and its results. The records are read when the window opens and dropped when it closes
  (see `SearchIndex`).
  """

  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.InvoiceSourceBadge
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.InvoicingBadges
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Infrastructure.Hooks.RequireOrganization
  alias FirmowidWeb.Search.Components.SearchButton
  alias FirmowidWeb.Search.Utilities.SearchIndex

  # Several kinds share the window, so each shows its first records and a way to the rest.
  @shown_of_several 5
  @shown_of_one 50

  @impl true
  def mount(_params, session, socket) do
    socket =
      AshAuthentication.Phoenix.LiveSession.assign_new_resources(socket, session, otp_app: :firmowid)

    case RequireOrganization.on_mount(:child, %{}, session, socket) do
      {:cont, socket} ->
        {:ok,
         assign(socket,
           open?: false,
           kinds: SearchIndex.kinds(socket.assigns.ash_scope),
           chosen: [],
           phrase: "",
           reading: [],
           records: %{},
           counts: %{},
           sections: nil
         ), layout: false}

      {:halt, socket} ->
        {:ok, socket, layout: false}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <dialog
      id={SearchButton.dialog_id()}
      phx-hook=".Palette"
      phx-mounted={JS.ignore_attributes("open")}
      aria-label={gettext("Search")}
      class="mx-auto mt-[12vh] mb-auto h-[min(38rem,76dvh)] w-[calc(100vw-2rem)] max-w-3xl flex-col overflow-hidden rounded-sm bg-white text-sm text-grey-900 backdrop:bg-black/60 open:flex max-md:m-0 max-md:h-dvh max-md:max-h-none max-md:w-full max-md:max-w-none max-md:rounded-none"
    >
      <div class="flex flex-col gap-3 px-4 pt-4 pb-3 max-md:pt-2">
        <div class="flex items-center gap-1 max-md:-mr-3">
          <form id="app-search-form" phx-change="search" phx-submit="search" class="flex-1">
            <.search_field
              name="szukaj"
              value={@phrase}
              placeholder={gettext("Name, number or amount")}
              size="big"
              autocomplete="off"
              maxlength="200"
              role="combobox"
              aria-expanded="true"
              aria-controls="app-search-results"
              phx-debounce="120"
              class="max-md:[&_input]:h-12 max-md:[&_input]:text-base [&_input::-webkit-search-cancel-button]:hidden"
            />
          </form>
          <.button
            type="button"
            variant="unstyled"
            data-close
            aria-label={gettext("Close")}
            class="flex size-12 shrink-0 cursor-pointer items-center justify-center rounded-sm text-black md:hidden"
          >
            <.figma_icon name="close" class="size-6" />
          </.button>
        </div>
        <.toggle_bar :if={length(@kinds) > 1} id="app-search-kinds" label={gettext("Show only")}>
          <:toggle
            :for={kind <- @kinds}
            chosen={kind in @chosen}
            count={@counts[kind]}
            phx-click={JS.push("toggle_kind", value: %{kind: kind})}
          >
            {kind_label(kind)}
          </:toggle>
        </.toggle_bar>
      </div>

      <div
        id="app-search-results"
        role="listbox"
        data-phrase={@sections && @phrase}
        aria-label={gettext("Results")}
        class="min-h-0 flex-1 overflow-y-auto overscroll-contain px-2 pb-3"
      >
        <.placeholders :if={is_nil(@sections)} />
        <.nothing_found
          :if={@sections == []}
          phrase={@phrase}
          elsewhere={if @chosen != [], do: @counts |> Map.values() |> Enum.sum(), else: 0}
        />
        <div
          :for={section <- @sections || []}
          :key={section.kind}
          id={"app-search-#{section.kind}"}
          role="group"
          aria-label={section_label(section.kind)}
          class="not-first:mt-4"
        >
          <p class="flex h-8 items-center gap-2 px-2 font-medium" aria-hidden="true">
            {section_label(section.kind)}
            <span :if={@phrase != ""} class="font-normal text-grey-600 tabular-nums">
              {section.count}
            </span>
          </p>
          <.result :for={record <- section.records} :key={record.id} record={record} />
          <.button
            :if={section.more?}
            id={"app-search-#{section.kind}-more"}
            type="button"
            variant="unstyled"
            role="option"
            data-option
            tabindex="-1"
            phx-click={JS.push("show_kind", value: %{kind: section.kind})}
            class={["h-9 cursor-pointer gap-1! text-grey-700", option_styles()]}
          >
            {if @phrase == "",
              do: gettext("Show more"),
              else: gettext("Show all %{count}", count: section.count)}
            <Lucideicons.chevron_right class="size-4" aria-hidden="true" />
          </.button>
          <p :if={section.cut?} class="px-2 pt-2 text-grey-600">
            {gettext("These are the first %{count}. Type more to narrow them down.",
              count: length(section.records)
            )}
          </p>
        </div>
      </div>

      <%!-- For a keyboard only; on phones there is none. --%>
      <div
        aria-hidden="true"
        class="flex gap-4 border-t border-grey-200 px-4 py-2.5 text-xs text-grey-600 max-md:hidden"
      >
        <span><kbd class="font-sans text-grey-900">↑ ↓</kbd> {pgettext("keyboard hint", "choose")}</span>
        <span><kbd class="font-sans text-grey-900">Enter</kbd> {pgettext("keyboard hint", "open")}</span>
        <span><kbd class="font-sans text-grey-900">Esc</kbd> {pgettext("keyboard hint", "close")}</span>
        <SearchButton.shortcut class="ml-auto" />
      </div>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".Palette">
        // The window opens and closes in the browser, at once; the server follows. The cursor stays
        // in the field while the arrows move the chosen result, which Enter opens.
        const MAC = /Mac|iP/.test(navigator.platform)

        export default {
          mounted() {
            this.input = this.el.querySelector("input[type=search]")
            this.onShortcut = (event) => {
              const held = MAC ? event.metaKey && !event.ctrlKey : event.ctrlKey && !event.metaKey
              if (!held || event.shiftKey || event.altKey) return
              // A Cyrillic layout types another letter with the same key.
              const key = event.key?.toLowerCase()
              if (key !== "k" && (event.code !== "KeyK" || /^[a-z]$/.test(key))) return
              event.preventDefault()
              if (event.repeat) return
              if (this.el.open) this.el.close()
              else this.open([])
            }
            window.addEventListener("keydown", this.onShortcut)
            // Moved to the next page while open, the window would stay but no longer cover it.
            this.onNavigate = ({ detail }) => (detail.pop || !detail.patch) && this.el.close()
            window.addEventListener("phx:navigate", this.onNavigate)
            this.el.addEventListener("search:open", ({ detail }) => this.open(detail.kinds))
            this.el.addEventListener("keydown", (event) => this.keydown(event))
            this.el.addEventListener("click", (event) => this.click(event))
            this.el.addEventListener("mousemove", ({ target }) => {
              const option = target.closest("[data-option]")
              if (option && option !== this.option()) this.choose(option)
            })
            this.el.addEventListener("close", () => {
              this.lockScroll(false)
              this.entered = false
              this.pushEvent("close", {})
            })
          },
          // New results start from the first; the same ones, sent again, keep the chosen one.
          updated() {
            const phrase = this.input.value
            const kept = phrase === this.phrase && document.getElementById(this.chosen)
            this.phrase = phrase
            if (this.answered()) this.reopened = false
            this.choose(kept || this.options()[0])
            if (this.entered && this.answered()) this.enter()
          },
          // The server starts anew, closed and without records. Until they are read it is asked once,
          // because a read that fails restarts it too.
          reconnected() {
            if (!this.el.open || this.reopened) return
            this.reopened = true
            this.pushEvent("open", { kinds: this.kinds })
          },
          destroyed() {
            window.removeEventListener("keydown", this.onShortcut)
            window.removeEventListener("phx:navigate", this.onNavigate)
            this.lockScroll(false)
          },
          open(kinds) {
            this.kinds = kinds
            this.reopened = false
            if (!this.el.open) this.el.showModal()
            this.lockScroll(true)
            this.input.focus()
            this.input.select()
            this.pushEvent("open", { kinds })
          },
          // On the root element, because a modal under this window keeps its own lock on the body.
          lockScroll(locked) {
            document.documentElement.classList.toggle("overflow-hidden", locked)
          },
          // Whether the results are those of the phrase in the field, not of the one before it.
          answered() {
            return this.el.querySelector("[role=listbox]").dataset.phrase === this.input.value.trim()
          },
          // Enter pressed ahead of the results waits for them.
          enter() {
            this.entered = !this.answered()
            if (!this.entered) this.option()?.click()
          },
          options() {
            return [...this.el.querySelectorAll("[data-option]")]
          },
          option() {
            return this.el.querySelector("[data-option][aria-selected=true]")
          },
          choose(option) {
            this.option()?.removeAttribute("aria-selected")
            this.chosen = option?.id
            if (!option) return this.input.removeAttribute("aria-activedescendant")
            option.setAttribute("aria-selected", "true")
            this.input.setAttribute("aria-activedescendant", option.id)
          },
          keydown(event) {
            if (event.isComposing) return
            this.entered = false
            if (event.key === "Escape") {
              // Only this window closes, not a modal it opened over.
              event.preventDefault()
              event.stopPropagation()
              this.el.close()
            } else if (event.key === "ArrowDown" || event.key === "ArrowUp") {
              event.preventDefault()
              const options = this.options()
              const from = options.indexOf(this.option())
              const to = Math.min(Math.max(from + (event.key === "ArrowDown" ? 1 : -1), 0), options.length - 1)
              this.choose(options[to])
              // Up to the first one, its heading shows too.
              if (to === 0) this.el.querySelector("[role=listbox]").scrollTop = 0
              else options[to]?.scrollIntoView({ block: "nearest" })
            } else if (event.key === "Enter" && event.target === this.input) {
              event.preventDefault()
              this.enter()
            }
          },
          click(event) {
            if (event.target === this.el || event.target.closest("[data-close]")) return this.el.close()
            // A result opened in a new tab leaves the window for the next one.
            if (event.target.closest("a[data-option]") && !(event.metaKey || event.ctrlKey || event.shiftKey))
              this.el.close()
          }
        }
      </script>
    </dialog>
    """
  end

  attr :record, :map, required: true

  defp result(assigns) do
    ~H"""
    <.link
      id={"app-search-option-#{@record.id}"}
      kind="unstyled"
      navigate={@record.path}
      role="option"
      data-option
      tabindex="-1"
      class={["min-h-13 py-1.5", option_styles()]}
    >
      <span class="flex w-9 shrink-0 justify-center"><.badge_of badge={@record.badge} /></span>
      <span class="flex min-w-0 flex-1 flex-col">
        <span class="truncate font-medium">
          {if @record.title in [nil, ""],
            do: pgettext("search result", "No name"),
            else: @record.title}
        </span>
        <span :if={@record.detail != ""} class="truncate text-xs text-grey-600">{@record.detail}</span>
      </span>
      <span :if={@record.archived?} class="shrink-0 text-xs text-grey-600">
        {pgettext("search result", "Archived")}
      </span>
      <span :if={@record.amount} class="flex shrink-0 flex-col items-end tabular-nums">
        <span class="font-medium">{@record.amount}</span>
        <span class="text-xs text-grey-600">{@record.date}</span>
      </span>
    </.link>
    """
  end

  attr :badge, :any, required: true

  defp badge_of(%{badge: {:invoice, variant}} = assigns) do
    assigns = assign(assigns, :variant, variant)
    ~H"<.invoice_source_badge variant={@variant} />"
  end

  defp badge_of(%{badge: {:bank, bank}} = assigns) do
    assigns = assign(assigns, :bank, bank)
    ~H|<.bank_badge bank={@bank} size="mini" />|
  end

  defp badge_of(%{badge: {:expected, direction}} = assigns) do
    assigns = assign(assigns, :direction, direction)
    ~H"<.expected_transaction_badge direction={@direction} />"
  end

  defp badge_of(%{badge: {:icon, name}} = assigns) do
    assigns = assign(assigns, :name, name)

    ~H"""
    <.figma_icon name={@name} class="size-5 text-grey-600" />
    """
  end

  # The rows still being read.
  defp placeholders(assigns) do
    ~H"""
    <div class="flex flex-col gap-2 px-2 pt-2 motion-safe:animate-pulse" aria-hidden="true">
      <div :for={_row <- 1..6} class="h-11 rounded-xs bg-grey-100"></div>
    </div>
    """
  end

  attr :phrase, :string, required: true
  attr :elsewhere, :integer, required: true, doc: "matches among the kinds left out"

  defp nothing_found(assigns) do
    ~H"""
    <.empty_state
      id="app-search-empty"
      title={
        if @phrase == "",
          do: gettext("There is nothing here yet."),
          else: gettext("Nothing matches “%{phrase}”.", phrase: @phrase)
      }
      class="mx-2 mt-2"
    >
      <:icon><.search_icon /></:icon>
      <span :if={@phrase != "" and @elsewhere == 0}>
        {gettext("Try a part of the name or the number, or the amount alone.")}
      </span>
      <:action :if={@elsewhere > 0}>
        <.button type="button" variant="tertiary" size="small" phx-click="show_all_kinds">
          {ngettext("Show %{count} result elsewhere", "Show %{count} results elsewhere", @elsewhere)}
        </.button>
      </:action>
    </.empty_state>
    """
  end

  # The chosen result is marked for the arrows and the pointer; a phone has neither.
  defp option_styles,
    do:
      "flex w-full scroll-my-2 items-center gap-3 rounded-xs px-2 text-left active:bg-grey-100 md:aria-selected:bg-grey-100"

  @impl true
  def handle_event("open", %{"kinds" => names}, socket) do
    %{kinds: kinds, chosen: before, reading: reading, ash_scope: scope} = socket.assigns
    chosen = Enum.filter(kinds, &(to_string(&1) in names))

    # Opened again before the last reads ended, the window waits for those instead of adding more.
    socket =
      Enum.reduce(
        kinds -- reading,
        assign(socket, open?: true, chosen: chosen, reading: kinds),
        fn kind, socket ->
          start_async(socket, {:records, kind}, fn -> SearchIndex.read(kind, scope) end)
        end
      )

    # The results of the last time stay on screen until read again.
    {:noreply, if(chosen == before, do: socket, else: assign(socket, :sections, nil))}
  end

  def handle_event("close", _params, socket), do: {:noreply, assign(socket, open?: false, records: %{})}

  def handle_event("search", %{"szukaj" => phrase}, socket),
    do: {:noreply, socket |> assign(:phrase, String.trim(phrase)) |> assign_results()}

  def handle_event("toggle_kind", %{"kind" => name}, socket) do
    %{kinds: kinds, chosen: chosen} = socket.assigns

    {:noreply,
     socket
     |> assign(:chosen, Enum.filter(kinds, &(to_string(&1) == name != &1 in chosen)))
     |> assign_results()}
  end

  def handle_event("show_kind", %{"kind" => name}, socket) do
    {:noreply,
     socket
     |> assign(:chosen, Enum.filter(socket.assigns.kinds, &(to_string(&1) == name)))
     |> assign_results()}
  end

  def handle_event("show_all_kinds", _params, socket), do: {:noreply, socket |> assign(:chosen, []) |> assign_results()}

  @impl true
  def handle_async({:records, kind}, {:ok, records}, socket) do
    socket = update(socket, :reading, &List.delete(&1, kind))

    # Read too late, the records have no window to show them.
    if socket.assigns.open?,
      do: {:noreply, socket |> update(:records, &Map.put(&1, kind, records)) |> assign_results()},
      else: {:noreply, socket}
  end

  def handle_async({:records, _kind}, {:exit, reason}, _socket), do: exit(reason)

  # The sections wait until every shown kind is read, so the rows do not jump as kinds arrive.
  defp assign_results(socket) do
    %{kinds: kinds, chosen: chosen, phrase: phrase, records: records} = socket.assigns

    matching =
      Map.new(records, fn {kind, records} -> {kind, SearchIndex.filter(records, phrase)} end)

    shown = shown_kinds(kinds, chosen, phrase)

    sections =
      if Enum.all?(shown, &is_map_key(matching, &1)) do
        shown |> Enum.map(&{&1, matching[&1]}) |> Enum.reject(&(elem(&1, 1) == [])) |> sections()
      end

    assign(socket,
      sections: sections,
      # A kind without a match shows no number, which leaves the others room.
      counts:
        if(phrase == "",
          do: %{},
          else: for({kind, [_ | _] = found} <- matching, into: %{}, do: {kind, length(found)})
        )
    )
  end

  # Before anything is typed, the newest documents are worth showing, the first names of long
  # alphabetical lists are not, unless they were asked for.
  defp shown_kinds(kinds, [], ""), do: Enum.filter(kinds, &SearchIndex.dated?/1)
  defp shown_kinds(kinds, [], _phrase), do: kinds
  defp shown_kinds(_kinds, chosen, _phrase), do: chosen

  defp sections(found) do
    one? = match?([_one], found)
    limit = if one?, do: @shown_of_one, else: @shown_of_several

    Enum.map(found, fn {kind, records} ->
      count = length(records)

      %{
        kind: kind,
        count: count,
        records: Enum.take(records, limit),
        more?: count > limit and not one?,
        cut?: count > limit and one?
      }
    end)
  end

  defp kind_label(:sales), do: gettext("Sales")
  defp kind_label(:costs), do: pgettext("search kind", "Purchases")
  defp kind_label(:transactions), do: gettext("Transactions")
  defp kind_label(:counterparties), do: pgettext("management navigation", "Counterparties")
  defp kind_label(:projects), do: pgettext("management navigation", "Projects")
  defp kind_label(:team), do: pgettext("sidebar", "Team")

  defp section_label(:sales), do: pgettext("search kind", "Sales invoices")
  defp section_label(:costs), do: pgettext("search kind", "Purchase invoices")
  defp section_label(kind), do: kind_label(kind)
end
