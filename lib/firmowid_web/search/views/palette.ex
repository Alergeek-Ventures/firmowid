defmodule FirmowidWeb.Search.Views.Palette do
  @moduledoc """
  The search shared by the whole app: a window over the page, opened with ⌘K (Ctrl K), by the
  search buttons of the lists or from the menu.

  The bar at its top narrows the results to chosen kinds of records as the inbox narrows its queue
  to categories: any number at once, and none chosen means all of them. A list's button opens the
  window with the list's own kinds chosen, the shortcut with none.

  The page of a transaction opens the same window to choose the invoice the transfer paid. It then holds
  only cost invoices for an expense and only sales invoices for an income, at first the unmatched ones,
  and the chosen one goes back to that page to be matched. An invoice paid in parts has several
  transfers, so the matched ones can be shown too.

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
           transaction: nil,
           unmatched_only?: true,
           elsewhere: 0,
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
        <.paid_by
          :if={@transaction}
          transaction={@transaction}
          unmatched_only?={@unmatched_only?}
          counts={@counts}
        />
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
          elsewhere={@elsewhere}
          choice?={@transaction != nil}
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
            <%!-- Choosing an invoice, the filter above already shows the number. --%>
            <span
              :if={@phrase != "" and is_nil(@transaction)}
              class="font-normal text-grey-600 tabular-nums"
            >
              {section.count}
            </span>
          </p>
          <.result
            :for={record <- section.records}
            :key={record.id}
            record={record}
            choice?={@transaction != nil}
          />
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
        <span><kbd class="font-sans text-grey-900">Enter</kbd> {if @transaction,
          do: pgettext("keyboard hint", "match"),
          else: pgettext("keyboard hint", "open")}</span>
        <span><kbd class="font-sans text-grey-900">Esc</kbd> {pgettext("keyboard hint", "close")}</span>
        <SearchButton.shortcut class="ml-auto" />
      </div>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".Palette">
        // The window opens and closes in the browser, at once; the server follows. The cursor stays
        // in the field while the arrows move the chosen result, which Enter opens.
        const MAC = /Mac|iP/.test(navigator.platform)

        export default {
          mounted() {
            this.transaction = null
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
            this.el.addEventListener("search:open", ({ detail }) => this.open(detail.kinds, detail.transaction_id))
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
            // Enter matches an invoice at once, so none is chosen before a phrase, an arrow or the pointer.
            this.choose(kept || (this.transaction && phrase === "" ? null : this.options()[0]))
            if (this.entered && this.answered()) this.enter()
          },
          // The server starts anew, closed and without records. Until they are read it is asked once,
          // because a read that fails restarts it too.
          reconnected() {
            if (!this.el.open || this.reopened) return
            this.reopened = true
            this.pushOpen()
          },
          destroyed() {
            window.removeEventListener("keydown", this.onShortcut)
            window.removeEventListener("phx:navigate", this.onNavigate)
            this.lockScroll(false)
          },
          open(kinds, transaction = null) {
            // Choosing an invoice always starts empty, and the search of the app keeps its phrase
            // meanwhile. The results still on screen are of the last time: Enter must not match one.
            if (transaction || this.transaction) {
              if (!this.transaction) this.searched = this.input.value
              this.input.value = transaction ? "" : this.searched
              this.choose(null)
            }
            this.kinds = kinds
            this.transaction = transaction
            this.reopened = false
            if (!this.el.open) this.el.showModal()
            this.lockScroll(true)
            this.input.focus()
            this.input.select()
            this.pushOpen()
          },
          pushOpen() {
            this.pushEvent("open", { kinds: this.kinds, transaction_id: this.transaction, phrase: this.input.value })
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
            const result = event.target.closest("[data-result]")
            // A result opened in a new tab leaves the window for the next one.
            const newTab = result?.href && (event.metaKey || event.ctrlKey || event.shiftKey)
            if (result && !newTab) this.el.close()
          }
        }
      </script>
    </dialog>
    """
  end

  attr :transaction, :map, required: true
  attr :unmatched_only?, :boolean, required: true
  attr :counts, :map, required: true

  # The transfer stands above the invoices with its amount in their column, to compare them.
  defp paid_by(assigns) do
    ~H"""
    <div id="app-search-transaction" class="flex flex-col gap-3">
      <div class={[
        "-mx-2 flex min-h-13 items-center gap-3 rounded-xs px-2 py-1.5",
        if(Money.negative?(@transaction.amount), do: "bg-rust-200", else: "bg-teal-200")
      ]}>
        <.record_row record={@transaction} />
      </div>
      <.segment_bar id="app-search-matching" label={gettext("Filters")} fill>
        <:segment
          active={@unmatched_only?}
          count={@counts[:unmatched]}
          phx-click={JS.push("filter_matching", value: %{unmatched_only: true})}
        >
          {pgettext("list filter", "Unmatched")}
        </:segment>
        <:segment
          active={!@unmatched_only?}
          count={@counts[:all]}
          phx-click={JS.push("filter_matching", value: %{unmatched_only: false})}
        >
          {gettext("All")}
        </:segment>
      </.segment_bar>
    </div>
    """
  end

  attr :record, :map, required: true
  attr :choice?, :boolean, required: true, doc: "the result is chosen for a page, not opened"

  defp result(%{choice?: true} = assigns) do
    ~H"""
    <.button
      id={"app-search-option-#{@record.id}"}
      type="button"
      variant="unstyled"
      phx-click={
        JS.push("connect_invoice", target: "#transaction-show", value: %{invoice_id: @record.id})
      }
      role="option"
      data-option
      data-result
      tabindex="-1"
      class={["min-h-13 cursor-pointer py-1.5", option_styles()]}
    >
      <.record_row record={@record} note={status_note(@record.status)} />
    </.button>
    """
  end

  defp result(assigns) do
    ~H"""
    <.link
      id={"app-search-option-#{@record.id}"}
      kind="unstyled"
      navigate={@record.path}
      role="option"
      data-option
      data-result
      tabindex="-1"
      class={["min-h-13 py-1.5", option_styles()]}
    >
      <.record_row
        record={@record}
        note={result_note(@record)}
      />
    </.link>
    """
  end

  attr :record, :map, required: true
  attr :note, :string, default: nil

  defp record_row(assigns) do
    ~H"""
    <span class="flex w-9 shrink-0 justify-center"><.badge_of badge={@record.badge} /></span>
    <span class="flex min-w-0 flex-1 flex-col">
      <span class="truncate font-medium">
        {if @record.title in [nil, ""],
          do: pgettext("search result", "No name"),
          else: @record.title}
      </span>
      <span :if={@record.detail != ""} class="truncate text-xs text-grey-600">{@record.detail}</span>
    </span>
    <span :if={@note} class="shrink-0 text-xs text-grey-600">{@note}</span>
    <span :if={@record.amount} class="flex shrink-0 flex-col items-end tabular-nums">
      <span class="font-medium">{@record.amount}</span>
      <span class="text-xs text-grey-600">{@record.date}</span>
    </span>
    """
  end

  defp result_note(%{archived?: true}), do: pgettext("search result", "Archived")
  defp result_note(%{badge: :expected_invoice, status: :skipped}), do: gettext("Skipped")
  defp result_note(_record), do: nil

  defp status_note(:matched), do: pgettext("search result", "Matched")
  defp status_note(:skipped), do: gettext("Skipped")
  defp status_note(:pending), do: nil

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

  defp badge_of(%{badge: :expected_invoice} = assigns) do
    ~H|<.expected_transaction_badge direction="income" label={gettext("Invoice forecast")} />|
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
  attr :elsewhere, :integer, required: true, doc: "matches among the records left out"
  attr :choice?, :boolean, required: true

  defp nothing_found(assigns) do
    ~H"""
    <.empty_state
      id="app-search-empty"
      title={
        cond do
          @phrase != "" -> gettext("Nothing matches “%{phrase}”.", phrase: @phrase)
          @elsewhere > 0 -> gettext("No unmatched invoices.")
          true -> gettext("There is nothing here yet.")
        end
      }
      class="mx-2 mt-2"
    >
      <:icon><.search_icon /></:icon>
      <span :if={@phrase != "" and @elsewhere == 0}>
        {gettext("Try a part of the name or the number, or the amount alone.")}
      </span>
      <:action :if={@elsewhere > 0}>
        <.button type="button" variant="tertiary" size="small" phx-click="show_elsewhere">
          {if @choice?,
            do:
              ngettext(
                "Show %{count} invoice among all",
                "Show %{count} invoices among all",
                @elsewhere
              ),
            else:
              ngettext(
                "Show %{count} result elsewhere",
                "Show %{count} results elsewhere",
                @elsewhere
              )}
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
  # A tab loaded before a deploy sends only the kinds.
  def handle_event("open", %{"kinds" => names} = params, socket) do
    %{reading: reading, ash_scope: scope} = before = socket.assigns
    id = params["transaction_id"]
    transaction = id && SearchIndex.read_transaction(id, scope)

    kinds =
      cond do
        is_nil(transaction) -> SearchIndex.kinds(scope)
        Money.negative?(transaction.amount) -> [:costs]
        true -> [:sales]
      end

    socket =
      assign(socket,
        open?: true,
        kinds: kinds,
        chosen: Enum.filter(kinds, &(to_string(&1) in names)),
        transaction: transaction,
        unmatched_only?: true,
        phrase: String.trim(params["phrase"] || before.phrase),
        reading: Enum.uniq(reading ++ kinds)
      )

    # Opened again before the last reads ended, the window waits for those instead of adding more.
    socket =
      Enum.reduce(kinds -- reading, socket, fn kind, socket ->
        start_async(socket, {:records, kind}, fn -> SearchIndex.read(kind, scope) end)
      end)

    # The same search shows the results of the last time until they are read again. A choice starts
    # anew: an invoice matched since then must not be offered as unmatched.
    same? =
      is_nil(transaction) and
        Map.take(before, [:transaction, :chosen, :phrase]) ==
          Map.take(socket.assigns, [:transaction, :chosen, :phrase])

    {:noreply, if(same?, do: socket, else: assign(socket, sections: nil, counts: %{}))}
  end

  # The invoices to choose from go at once: opened as the ordinary search, the window must not
  # match one of them before the new results arrive.
  def handle_event("close", _params, %{assigns: %{transaction: %{}}} = socket),
    do: {:noreply, assign(socket, open?: false, records: %{}, counts: %{}, sections: nil)}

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

  def handle_event("filter_matching", %{"unmatched_only" => unmatched_only?}, socket),
    do: {:noreply, socket |> assign(:unmatched_only?, unmatched_only?) |> assign_results()}

  def handle_event("show_elsewhere", _params, socket),
    do: {:noreply, socket |> assign(chosen: [], unmatched_only?: false) |> assign_results()}

  @impl true
  def handle_async({:records, kind}, {:ok, records}, socket) do
    socket = update(socket, :reading, &List.delete(&1, kind))

    # Read too late, the records have no window to show them, or it holds other kinds by now.
    if socket.assigns.open? and kind in socket.assigns.kinds,
      do: {:noreply, socket |> update(:records, &Map.put(&1, kind, records)) |> assign_results()},
      else: {:noreply, socket}
  end

  def handle_async({:records, _kind}, {:exit, reason}, _socket), do: exit(reason)

  # The sections wait until every shown kind is read, so the rows do not jump as kinds arrive.
  defp assign_results(socket) do
    %{kinds: kinds, chosen: chosen, transaction: transaction, phrase: phrase, records: records} =
      socket.assigns

    # For a transfer, only the invoices it can be linked to.
    found =
      Map.new(records, fn {kind, records} ->
        records = if transaction, do: Enum.filter(records, & &1.linkable?), else: records
        {kind, SearchIndex.filter(records, phrase)}
      end)

    unmatched = if transaction, do: unmatched(found)
    matching = if transaction && socket.assigns.unmatched_only?, do: unmatched, else: found

    shown = shown_kinds(kinds, chosen, phrase)

    sections =
      if Enum.all?(shown, &is_map_key(matching, &1)) do
        shown |> Enum.map(&{&1, matching[&1]}) |> Enum.reject(&(elem(&1, 1) == [])) |> sections()
      end

    assign(socket,
      sections: sections,
      counts:
        if(transaction,
          do: matching_counts(unmatched, found),
          else: kind_counts(found, phrase)
        ),
      # Offered when nothing shows, so everything found is among the records left out.
      elsewhere:
        if(phrase == "" and is_nil(transaction),
          do: 0,
          else: count(found)
        )
    )
  end

  defp unmatched(found) do
    Map.new(found, fn {kind, records} ->
      {kind, Enum.filter(records, &(&1.status == :pending))}
    end)
  end

  # Still being read, the invoices have no number yet; zero would say there are none.
  defp matching_counts(_unmatched, found) when found == %{}, do: %{}
  defp matching_counts(unmatched, found), do: %{unmatched: count(unmatched), all: count(found)}

  # A kind without a match shows no number, which leaves the others room.
  defp kind_counts(_found, ""), do: %{}

  defp kind_counts(found, _phrase), do: for({kind, [_ | _] = records} <- found, into: %{}, do: {kind, length(records)})

  defp count(found), do: found |> Map.values() |> Enum.map(&length/1) |> Enum.sum()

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
  defp kind_label(:costs), do: pgettext("search kind", "Costs")
  defp kind_label(:transactions), do: gettext("Transactions")
  defp kind_label(:counterparties), do: pgettext("management navigation", "Counterparties")
  defp kind_label(:projects), do: pgettext("management navigation", "Projects")
  defp kind_label(:team), do: pgettext("sidebar", "Team")

  defp section_label(:sales), do: pgettext("search kind", "Sales invoices")
  defp section_label(:costs), do: pgettext("search kind", "Cost invoices")
  defp section_label(kind), do: kind_label(kind)
end
