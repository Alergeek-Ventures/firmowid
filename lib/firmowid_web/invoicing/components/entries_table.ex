defmodule FirmowidWeb.Invoicing.Components.EntriesTable do
  @moduledoc false
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.InvoiceSourceBadge
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.InvoicingBadges
  import FirmowidWeb.Invoicing.Components.StatusButton
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.MarginScheme
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceChain
  alias Firmowid.Invoicing.TransactionGroup
  alias Firmowid.Ksef.SubmissionInfo
  alias FirmowidWeb.Analysis.Components.ProjectCell
  alias FirmowidWeb.Invoicing.Components.InvoicePage
  alias FirmowidWeb.Invoicing.Components.MatchCell
  alias FirmowidWeb.Invoicing.Components.Recurrence
  alias FirmowidWeb.Invoicing.Utilities.BankBadges
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  attr :invoicing_entries, :list,
    required: true,
    doc: "the rows to show, or nil while they load, which shows placeholder rows"

  attr :mode, :atom, required: true

  attr :by_month, :boolean,
    default: false,
    doc: "the list of every month, whose months are separated by a heading row"

  attr :opening_month, Date,
    default: nil,
    doc:
      "month the list of every month opens at once its rows arrive, when newer months (forecasts) come before it, unless the reader returns to their place on the list"

  attr :more_loading, :boolean,
    default: false,
    doc: "rows still on their way below the ones shown, which placeholder rows stand for"

  attr :load_newer, :string,
    default: nil,
    doc: "event loading newer rows when the table's start comes into view"

  attr :load_more, :string,
    default: nil,
    doc: "event loading more rows when the table's end comes into view"

  attr :return_to, :string, default: nil
  attr :can_write_invoicing, :boolean, default: true

  attr :scope, :any,
    default: nil,
    doc: "the scope a matched transaction's row reads its match with; without it the row only shows the status"

  attr :matching_visible, :boolean,
    default: true,
    doc:
      "whether the member sees which entries are matched; without it a sales invoice shows only its draft and KSeF state"

  attr :bank_connected, :boolean,
    default: true,
    doc: "without a bank an invoice is marked as paid by hand instead of skipped in matching"

  attr :projects, :map,
    default: nil,
    doc: "project column settings (`projects`, `colors`, `scope`, `can_write`), or nil to hide it"

  attr :projects_loaded_at, :integer,
    default: nil,
    doc: "changes with every reload of the list, so the rows on screen read their projects again"

  attr :expanded_group_ids, :any,
    default: MapSet.new(),
    doc: "the ids of the transaction groups, and of the invoices with corrections or a pro forma, whose rows are shown"

  @invoice_columns ["party", "issue_date", "due_date", "status", "amount"]
  @transaction_columns ["party", "value_date", "booking_date", "status", "amount"]

  @column_labels [
    party: pgettext_noop("Counterparty", "entries table column"),
    issue_date: pgettext_noop("Issued", "entries table column"),
    value_date: pgettext_noop("Performed", "entries table column"),
    due_date: pgettext_noop("Payment due date", "entries table column"),
    booking_date: pgettext_noop("Booked", "entries table column"),
    status: pgettext_noop("Status", "entries table column"),
    amount: pgettext_noop("Amount", "entries table column")
  ]

  # Using map pattern match to avoid Dialyzer false positive about
  # LiveView internal assign fields (:__given__, etc.)
  defp get_sales_invoice_buyer_name(%{__struct__: SalesInvoice} = invoice) do
    invoice.effective_buyer_display_name_label || ""
  end

  def table(%{invoicing_entries: []} = assigns) do
    ~H"""
    <div class="flex min-h-[300px] flex-col items-center justify-center gap-4">
      <.icon name="hero-cloud-arrow-up" class="size-16 text-moss-700" />
      <p class="text-center text-black">
        {gettext("No transactions or documents for the selected date")}
      </p>
      <p class="text-center text-grey-700">
        {gettext("Drag files here to upload them")}
      </p>
    </div>
    """
  end

  def table(assigns) do
    assigns =
      assigns
      |> assign_new(:return_to, fn -> nil end)
      |> assign_new(:can_write_invoicing, fn -> true end)
      |> assign_new(:matching_visible, fn -> true end)
      |> assign_new(:bank_connected, fn -> true end)
      |> assign_new(:scope, fn -> nil end)
      |> assign_new(:projects, fn -> nil end)
      |> assign_new(:projects_loaded_at, fn -> nil end)
      |> assign_new(:load_newer, fn -> nil end)
      |> assign_new(:load_more, fn -> nil end)
      |> assign_new(:by_month, fn -> false end)
      |> assign_new(:opening_month, fn -> nil end)
      |> assign_new(:more_loading, fn -> false end)
      |> assign_new(:name_first_month, fn -> false end)
      |> assign_new(:expanded_group_ids, fn -> MapSet.new() end)
      |> then(&assign(&1, :wide_status, wide_status?(&1)))

    ~H"""
    <%!-- The hook keeps rows in place itself when rows load above, so the browser must not as well.
         A flex column stretches the table across the page, as its parent did before this wrapper.
         While the rows load, the table with its headings holds placeholder rows, so nothing moves
         when they arrive, and the hook is there from the start to put the reader back. --%>
    <div
      id="invoicing-entries-list"
      phx-hook=".MonthScroll"
      data-opening-month={@opening_month && Date.to_iso8601(@opening_month)}
      class={
        [
          # The headings stick under the bar, which is one row taller once its filters wrap.
          "@container/entries flex flex-col in-[:has([data-fold-wrap])]:[--page-header-height:7.25rem]",
          # Every status on a screen is equally wide: 164px beside "Mark as paid", else 128px.
          if(@wide_status, do: "[--status-width:10.25rem]", else: "[--status-width:8rem]"),
          @by_month && "[overflow-anchor:none]"
        ]
      }
    >
      <%!-- Coming into view (with a margin), each indicator loads the rows on its side. --%>
      <.load_indicator :if={@load_newer} event={@load_newer} />
      <span :if={is_nil(@invoicing_entries)} role="status" class="sr-only">
        {gettext("Loading entries")}
      </span>
      <table
        id="invoicing-entries"
        class={
          [
            # rows span the page at every width; from xl the fixed layout lets the party take
            # only what the fixed columns leave, so a long description cannot push the amount
            # off the screen; narrower tables size their columns to the content, which keeps
            # the party readable
            "w-full border-separate border-spacing-y-3 xl:table-fixed list-tiles:mt-0 list-tiles:block",
            # the headings start where they stick, so nothing moves as scrolling begins
            if(@by_month, do: "-mt-6", else: "-mt-8")
          ]
        }
      >
        <col
          :for={column <- columns(@mode, @projects)}
          class={[
            case column do
              "project" -> "w-48 in-data-[layout=sidebar]:max-[90rem]:hidden max-xl:hidden"
              "issue_date" -> "w-36"
              "booking_date" -> "w-44"
              "due_date" -> "w-44"
              "value_date" -> "w-36"
              "status" -> "w-[calc(var(--status-width)+2rem)]"
              "amount" -> "w-44"
              _ -> ""
            end
          ]}
        />
        <thead class={
          [
            "sticky z-1 bg-grey-100 list-tiles:hidden",
            # the list of every month (`Index`) has a taller bar, 1.25rem more than the plain page header
            if(@by_month,
              do: "top-[calc(var(--spacing-navbar)+var(--page-header-height)+1.25rem)]",
              else: "top-[calc(var(--spacing-navbar)+var(--page-header-height))]"
            )
          ]
        }>
          <tr>
            <th
              :for={column <- columns(@mode, @projects)}
              id={"header-#{column}"}
              phx-hook="ScrollStyle"
              data-classes="border-b-4 border-solid border-grey-700/40"
              data-scroll-offset="90"
              class={
                [
                  "h-[60px] py-2 text-left align-bottom text-xs font-normal text-grey-700 uppercase not-in-data-invoice-screen:role-table-header not-in-data-invoice-screen:text-grey-600",
                  column == "party" && "pl-5",
                  (column == "status" or String.ends_with?(column, "date")) && "max-xl:pr-3",
                  # The heading ends where the project pill does, not at its arrows: the cell's
                  # own 1.5rem, the selector's 0.5rem, and the arrows' 1rem with the gap before them.
                  column == "project" &&
                    "pr-14 text-right in-data-[layout=sidebar]:max-[90rem]:hidden max-xl:hidden"
                ]
              }
            >
              <.column_label column={column} />
            </th>
          </tr>
        </thead>
        <tbody class="list-tiles:flex list-tiles:flex-col list-tiles:gap-3">
          <.placeholder_rows
            :if={is_nil(@invoicing_entries)}
            columns={columns(@mode, @projects)}
            by_month={@by_month}
          />
          <%!-- Keyed, so rows loaded as the reader scrolls go to the browser alone, not with every row above. --%>
          <.entry_rows
            :for={entry <- @invoicing_entries || []}
            :key={entry_key(entry)}
            entry={entry}
            projects={@projects}
            projects_loaded_at={@projects_loaded_at}
            columns={columns(@mode, @projects)}
            return_to={@return_to}
            can_write_invoicing={@can_write_invoicing}
            matching_visible={@matching_visible}
            bank_connected={@bank_connected}
            scope={@scope}
            name_first_month={@name_first_month}
            expanded_group_ids={@expanded_group_ids}
          />
          <.placeholder_rows :if={@more_loading} columns={columns(@mode, @projects)} by_month={false} />
        </tbody>
      </table>
      <.load_indicator :if={@load_more} event={@load_more} />
      <script :type={Phoenix.LiveView.ColocatedHook} name=".MonthScroll">
        export default {
          // Rows pass out of sight here: under the column headings, which stick from md, or on
          // phones, where the headings are hidden, under the navbar, which the separators' scroll
          // margin matches.
          topEdge(separator) {
            const head = this.el.querySelector("thead");
            return head.offsetHeight
              ? parseFloat(getComputedStyle(head).top) + head.offsetHeight
              : parseFloat(getComputedStyle(separator).scrollMarginTop) || 0;
          },
          mounted() {
            this.sync = () => {
              const rows = Array.from(this.el.querySelectorAll("tr[data-month]"));
              // The month on top is the last whose separator passed out of sight. The first month
              // has none to pass from md, the column headings above it in its stead.
              const edge = rows[0] && this.topEdge(rows[0]) + 0.5;
              const current = rows.filter((row, index) =>
                index === 0 || row.getBoundingClientRect().top <= edge
              ).pop();
              if (current) {
                const {month, label} = current.dataset;
                document.getElementById("month")
                  ?.dispatchEvent(new CustomEvent("month-on-screen", {detail: {month, label}}));
              }
              // The server downloads the month on screen, so it hears of each new one.
              if (current && current.dataset.month !== this.month) {
                this.month = current.dataset.month;
                // Without a callback, a push while disconnected is an unhandled rejection;
                // `reconnected` sends the month again.
                this.pushEvent("visible-month", {month: this.month}, () => {});
              }
            };
            this.onScroll = () => {
              if (this.frame) return;
              this.frame = requestAnimationFrame(() => {
                this.frame = null;
                this.sync();
              });
            };
            window.addEventListener("scroll", this.onScroll, {passive: true});
            // Rows load ahead of the reader, before an indicator scrolls into view.
            this.observer = new IntersectionObserver(entries => {
              const entry = entries.find(entry => entry.isIntersecting);
              if (entry) this.load(entry.target.dataset.load);
            }, {rootMargin: "1200px 0px"});
            // Going back to the list, LiveView scrolls to the reader's place while the page holds
            // only placeholder rows, too short to get there, and then records where it stopped;
            // the place is read first, and once the rows are in the hook scrolls there again,
            // loading rows until the page reaches that far.
            // Once reached, the place is dropped, but the list still does not open at the opening
            // month, nor at the top of the page, where a place of 0 lies.
            this.restoreTo = window.history.state?.scroll;
            this.returning = this.restoreTo != null;
            // Going back between filters or months keeps this hook, and the place too; any
            // other navigation drops a place still being restored.
            this.onNavigate = ({detail}) => {
              this.restoreTo = detail.pop ? window.history.state?.scroll : null;
              this.returning = this.restoreTo != null;
            };
            window.addEventListener("phx:navigate", this.onNavigate);
            this.observe();
            this.sync();
            // A month the reader picks wins over the opening one still loading.
            this.handleEvent("scroll-to-month", ({month}) => {
              this.opening = null;
              this.scrollToMonth(month);
            });
            this.open();
          },
          // Forecasts fill the months ahead, so the newest month may lie in the future; once the
          // rows arrive, the list opens at the opening month instead, at once rather than gliding
          // past the forecasts. Rows load until the month is among them, from the top as for a
          // reader scrolling down, so going back finds the same place. A reader coming back keeps
          // their place, and rows read anew after new params open the list again.
          open() {
            const rows = Array.from(this.el.querySelectorAll("tr[data-month]"));
            if (!rows.length) {
              this.opened = false;
              this.opening = null;
              return;
            }
            if (this.opening) {
              const month = this.opening;
              if (rows.some(row => row.dataset.month <= month)) {
                this.opening = null;
                this.scrollToMonth(month, true);
              } else if (this.el.querySelector("table ~ [data-load]")) {
                // Pushed from within a patch, the event's reply would come before the rows it
                // adds, so the next rows are asked for once the patch is done.
                const event = this.el.querySelector("table ~ [data-load]").dataset.load;
                if (!this.loading) queueMicrotask(() => this.load(event));
              } else if (!this.el.querySelector("[data-placeholder]")) {
                // Every row is in and the month is older than all of them.
                this.opening = null;
              }
              return;
            }
            if (this.opened) return;
            this.opened = true;
            const month = this.el.dataset.openingMonth;
            if (this.returning || !month || rows[0].dataset.month <= month) return;
            this.opening = month;
            this.open();
          },
          restore() {
            if (!this.restoreTo || this.el.querySelector("[data-placeholder]")) return;
            window.scrollTo({top: this.restoreTo, behavior: "instant"});
            const more = this.el.querySelector("table ~ [data-load]");
            if (window.scrollY >= this.restoreTo - 1 || !more) this.restoreTo = null;
          },
          scrollToMonth(month, instant = false) {
            // Months run newest first; a month without entries scrolls to the next older one.
            const row = Array.from(this.el.querySelectorAll("tr[data-month]"))
              .find(row => row.dataset.month <= month);
            // No month to scroll to: the picker names the chosen one, so name the one on screen.
            // A jump still waiting for newer months is dropped, or it would override this choice.
            if (!row) {
              this.pending = null;
              return this.sync();
            }
            // A separator comes to rest just under the column headings, which makes its month
            // the one on top. The hidden one of the first month has no box, so its first row
            // comes to rest a row gap (12px) below them.
            const top = row.offsetHeight
              ? row.getBoundingClientRect().top + window.scrollY - this.topEdge(row)
              : row.nextElementSibling.getBoundingClientRect().top + window.scrollY - this.topEdge(row) - 12;
            // Newer months loading above show the first month's separator below the headings,
            // where the page cannot scroll it yet, so the scroll is repeated once they are in.
            this.pending = !row.offsetHeight && this.el.firstElementChild.dataset.load ? month : null;
            // Gliding across many months takes seconds, so a far month is shown at once.
            const far = Math.abs(top - window.scrollY) > 3 * window.innerHeight;
            window.scrollTo({top, behavior: far || instant ? "instant" : "smooth"});
          },
          observe() {
            this.observer.disconnect();
            this.el.querySelectorAll("[data-load]").forEach(indicator => this.observer.observe(indicator));
          },
          load(event) {
            if (this.loading) return;
            this.loading = true;
            // Rows added above move the rows down the page; scrolling by as much keeps the
            // first row on screen in place, whatever the reader scrolled meanwhile. A month's
            // heading may move up with them, so it does not hold the place.
            const anchor = Array.from(this.el.querySelectorAll("tbody tr:not([data-month])"))
              .find(row => row.getBoundingClientRect().bottom > 0);
            const pageTop = row => row.getBoundingClientRect().top + window.scrollY;
            const before = anchor && pageTop(anchor);
            this.pushEvent(event, {}, () => {
              if (anchor?.isConnected) window.scrollBy({top: pageTop(anchor) - before, behavior: "instant"});
              // `updated` ran before the scroll above, so the month on top is found again.
              this.sync();
              this.loading = false;
              if (this.pending) this.scrollToMonth(this.pending);
              this.restore();
              this.open();
              // Observing again reports an indicator still in range, which loads the next months.
              this.observe();
            });
          },
          // A patch may add rows, replace the indicators, or bring the rows in after placeholders.
          updated() {
            this.restore();
            this.open();
            this.sync();
            this.observe();
          },
          // Joining again reads the rows anew under placeholders, so the reader's place is kept.
          disconnected() {
            this.restoreTo = window.scrollY;
            this.returning = true;
          },
          // A reply lost with the connection would leave loading stuck, and the server, mounted
          // anew, no longer knows the month on screen. The rows are still to come, so it hears
          // of the last one seen.
          reconnected() {
            this.loading = false;
            if (this.month) this.pushEvent("visible-month", {month: this.month}, () => {});
            this.observe();
          },
          destroyed() {
            window.removeEventListener("scroll", this.onScroll);
            window.removeEventListener("phx:navigate", this.onNavigate);
            cancelAnimationFrame(this.frame);
            this.observer.disconnect();
          }
        }
      </script>
    </div>
    """
  end

  # Called in the template rather than assigned, so the rows see the columns change only
  # when the mode or the projects do, and are not sent again with every new row.
  # Rows are assigned to analysis projects before the dates, where the table is wide enough.
  defp columns(mode, nil = _projects), do: mode_columns(mode)
  defp columns(mode, _projects), do: mode |> mode_columns() |> List.insert_at(1, "project")

  defp mode_columns(:invoices), do: @invoice_columns
  defp mode_columns(:transactions), do: @transaction_columns

  defp entry_key({:month, month}), do: {:month, month}
  defp entry_key(%struct{id: id}), do: {struct, id}

  defp entry_rows(%{entry: {:month, month}} = assigns) do
    assigns = assign(assigns, :month, month)

    ~H"""
    <.month_row month={@month} name_first={@name_first_month} />
    """
  end

  defp entry_rows(%{entry: %TransactionGroup{}} = assigns) do
    ~H"""
    <.group_row
      group={@entry}
      projects={@projects}
      projects_loaded_at={@projects_loaded_at}
      columns={@columns}
      return_to={@return_to}
      can_write_invoicing={@can_write_invoicing}
      matching_visible={@matching_visible}
      bank_connected={@bank_connected}
      scope={@scope}
      expanded_group_ids={@expanded_group_ids}
    />
    """
  end

  # An invoice stands for its corrections, so its row shows its present state. The documents it
  # consists of, and the pro forma it was made from, fold under it as transactions do under their group.
  defp entry_rows(%{entry: %struct{} = invoice} = assigns) when struct in [SalesInvoice, CostInvoice] do
    corrections = correction_count(invoice)
    pro_forma = pro_forma(invoice)

    toggle =
      if corrections > 0 or pro_forma != nil,
        do: %{
          expanded: MapSet.member?(assigns.expanded_group_ids, invoice.id),
          corrections: corrections,
          pro_forma: pro_forma != nil
        }

    assigns = assign(assigns, toggle: toggle, pro_forma: pro_forma)

    ~H"""
    <.table_row
      projects={@projects}
      projects_loaded_at={@projects_loaded_at}
      columns={@columns}
      invoicing_entry={@entry}
      return_to={@return_to}
      can_write_invoicing={@can_write_invoicing}
      matching_visible={@matching_visible}
      bank_connected={@bank_connected}
      scope={@scope}
      toggle={@toggle}
    />
    <%= if @toggle && @toggle.expanded do %>
      <.document_row
        :for={{document, amount} <- documents(@entry)}
        invoice={@entry}
        document={document}
        amount={amount}
        projects={@projects}
        columns={@columns}
        return_to={@return_to}
      />
      <.table_row
        :if={@pro_forma}
        projects={@projects}
        projects_loaded_at={@projects_loaded_at}
        columns={@columns}
        invoicing_entry={@pro_forma}
        return_to={@return_to}
        can_write_invoicing={@can_write_invoicing}
        matching_visible={@matching_visible}
        bank_connected={@bank_connected}
        scope={@scope}
        nested
      />
    <% end %>
    """
  end

  defp entry_rows(assigns) do
    ~H"""
    <.table_row
      projects={@projects}
      projects_loaded_at={@projects_loaded_at}
      columns={@columns}
      invoicing_entry={@entry}
      return_to={@return_to}
      can_write_invoicing={@can_write_invoicing}
      matching_visible={@matching_visible}
      bank_connected={@bank_connected}
      scope={@scope}
    />
    """
  end

  attr :event, :string, required: true

  defp load_indicator(assigns) do
    ~H"""
    <div data-load={@event} role="status" class="flex justify-center py-6 text-grey-700">
      <Lucideicons.loader_circle class="size-6 motion-safe:animate-spin" aria-hidden="true" />
      <span class="sr-only">{gettext("Loading entries")}</span>
    </div>
    """
  end

  # A soft band passing across the blank rows tells that they are loading. Fixed to the
  # viewport, the band crosses the cells of a row as one. Without motion the rows only pulse.
  @shimmer "bg-white motion-safe:bg-[linear-gradient(90deg,transparent_35%,var(--color-grey-200)_50%,transparent_65%)] motion-safe:bg-size-[200%_100%] motion-safe:bg-fixed motion-safe:animate-shimmer motion-reduce:animate-pulse"
  # On phones a row is one tile, which carries the band itself.
  @tile_shimmer "list-tiles:bg-white list-tiles:motion-safe:bg-[linear-gradient(90deg,transparent_35%,var(--color-grey-200)_50%,transparent_65%)] list-tiles:motion-safe:bg-size-[200%_100%] list-tiles:motion-safe:bg-fixed list-tiles:motion-safe:animate-shimmer list-tiles:motion-reduce:animate-pulse"

  attr :columns, :list, required: true
  attr :by_month, :boolean, required: true

  # Blank rows where the first ones will be, cell by cell as the rows lay them out; on phones,
  # where the first month is named, a blank line holds its place.
  defp placeholder_rows(assigns) do
    assigns = assign(assigns, shimmer: @shimmer, tile_shimmer: @tile_shimmer)

    ~H"""
    <tr
      :if={@by_month}
      data-placeholder
      aria-hidden="true"
      class="hidden list-tiles:block list-tiles:h-[30px]"
    />
    <tr
      :for={_row <- 1..8}
      data-placeholder
      aria-hidden="true"
      class={["list-tiles:block list-tiles:h-[77px] list-tiles:rounded-lg", @tile_shimmer]}
    >
      <td
        :for={column <- @columns}
        class={[
          "h-14 p-0 list-tiles:hidden",
          column == "party" && "rounded-l-md",
          column == "amount" && "rounded-r-md",
          column == "project" && "in-data-[layout=sidebar]:max-[90rem]:hidden max-xl:hidden",
          @shimmer
        ]}
      />
    </tr>
    """
  end

  defp column_label(assigns) do
    assigns =
      assign(
        assigns,
        :label,
        if(assigns.column == "project",
          do: gettext("Project"),
          else:
            Gettext.pgettext(
              Firmowid.Gettext,
              "entries table column",
              Keyword.fetch!(@column_labels, String.to_existing_atom(assigns.column))
            )
        )
      )

    ~H"""
    {@label}
    """
  end

  # Separates the months of a list that spans all of them with a line naming the month.
  # From md the first month needs none: the column headings start it, and the month
  # picker above names the month on top. On phones the picker scrolls away, so there
  # every month is named; a list filtered down to few entries names its first month too,
  # as its months lie far apart.
  #
  # The line takes one cell and spans the row from it: a cell spanning every column would
  # make a column of its own while the project column is hidden, which takes room from
  # the others.
  defp month_row(assigns) do
    assigns = assign(assigns, :label, month_label(assigns.month))

    ~H"""
    <tr
      id={"month-#{Date.to_iso8601(@month)}"}
      data-month={Date.to_iso8601(@month)}
      data-label={@label}
      class={[
        "relative list-tiles:block list-tiles:scroll-mt-navbar md:list-tiles:scroll-mt-[calc(var(--spacing-navbar)+var(--page-header-height)+1.25rem)]",
        !@name_first && "list-table:first:hidden"
      ]}
    >
      <th scope="colgroup" class="h-[30px] p-0 font-medium list-tiles:block">
        <div class="absolute inset-0 flex items-center gap-4 pt-3 pb-1">
          <span class="h-px min-w-px flex-1 bg-grey-200"></span>
          <span class="text-caps-sm/[normal] whitespace-nowrap text-grey-600 uppercase not-in-data-invoice-screen:role-caps">{@label}</span>
          <span class="h-px min-w-px flex-1 bg-grey-200"></span>
        </div>
      </th>
    </tr>
    """
  end

  @doc "The month as a capitalized name and year, e.g. \"Listopad 2026\", as the month headings name it."
  @spec month_label(Date.t()) :: String.t()
  def month_label(month), do: month |> Firmowid.Cldr.Date.to_string!(format: "LLLL y") |> String.capitalize()

  attr :projects, :map, required: true
  attr :projects_loaded_at, :integer, required: true
  attr :columns, :list, required: true
  attr :invoicing_entry, :any, required: true
  attr :return_to, :string, required: true
  attr :can_write_invoicing, :boolean, required: true
  attr :matching_visible, :boolean, required: true
  attr :bank_connected, :boolean, required: true
  attr :scope, :any, required: true

  attr :toggle, :any,
    default: nil,
    doc:
      "what folds under the invoice (`corrections`, `pro_forma`) and whether it is `expanded`, or nil when nothing does"

  attr :nested, :boolean, default: false, doc: "marks a row shown under the one it belongs to"

  defp table_row(assigns) do
    assigns =
      assigns
      |> assign(
        :amount,
        case assigns.invoicing_entry do
          %Transaction{} -> Money.to_decimal(assigns.invoicing_entry.amount)
          %ExpectedTransaction{} -> Money.to_decimal(assigns.invoicing_entry.amount)
          %CostInvoice{} -> Money.to_decimal(assigns.invoicing_entry.effective_amount)
          %SalesInvoice{} -> Money.to_decimal(assigns.invoicing_entry.effective_amount)
          %ProFormaInvoice{} -> Money.to_decimal(assigns.invoicing_entry.amount)
          %ExpectedInvoice{} -> Money.to_decimal(assigns.invoicing_entry.amount)
        end
      )
      |> assign(:is_draft, draft?(assigns.invoicing_entry))
      |> assign(:is_income, income_for_entry(assigns.invoicing_entry))

    ~H"""
    <tr
      id={"#{@invoicing_entry.id}-row"}
      class={
        [
          mobile_row_styles(@is_draft),
          # The toggle makes the tile taller; the date stays right under the amount.
          @toggle && "list-tiles:grid-rows-[auto_1fr]"
        ]
      }
    >
      <td
        :for={column <- @columns}
        class={
          [
            "py-2 transition-[opacity,background-color,color] duration-200 ease-out",
            mobile_cell_styles(column),
            column == "project" && "pr-6 in-data-[layout=sidebar]:max-[90rem]:hidden max-xl:hidden",
            column == "party" &&
              "rounded-l-md px-5 text-ellipsis max-xl:max-w-72 @max-[50rem]/entries:max-w-52",
            (column == "status" or String.ends_with?(column, "date")) && "max-xl:pr-3",
            String.ends_with?(column, "date") && "font-light",
            column == "amount" && "rounded-r-md",
            # A draft is not issued yet: from md it lies on the page, outlined with a dashed
            # line, its amount on a faint grey. On phones it stays a white tile like the others.
            # Issued entries are white, with the amount filled.
            if(@is_draft,
              do: [
                "border-y border-dashed border-grey-300 list-tiles:bg-white",
                column == "party" && "border-l",
                column == "amount" && "border-r bg-grey-200/25",
                # Expected transactions are drafts on either side, so the amount keeps its direction.
                column == "amount" && if(@is_income, do: "text-teal-600", else: "text-rust-600")
              ],
              else: [
                "bg-white",
                column == "amount" && @is_income && "bg-teal-200! text-teal-800",
                column == "amount" && !@is_income && "bg-rust-200! text-rust-700"
              ]
            )
          ]
        }
      >
        <div class={
          [
            # this column has no defined width, so we limit the worst offenders "manually"
            column == "party" && party_width_styles(@projects),
            # required to display the "dot freshness" indicator that is rendered outside of the cell
            column != "amount" && "w-full truncate",
            column == "party" && (@nested or @toggle != nil) && "flex items-center gap-1.5 *:min-w-0",
            column == "party" && @toggle && "list-tiles:flex-wrap list-tiles:gap-y-1"
          ]
        }>
          <.icon
            :if={@nested and column == "party"}
            name="hero-arrow-turn-down-right"
            class="size-3 shrink-0 text-grey-600"
          />
          <.render_cell
            projects={@projects}
            projects_loaded_at={@projects_loaded_at}
            column={column}
            invoicing_entry={@invoicing_entry}
            return_to={@return_to}
            can_write_invoicing={@can_write_invoicing}
            matching_visible={@matching_visible}
            bank_connected={@bank_connected}
            scope={@scope}
          />
          <.documents_toggle
            :if={@toggle && column == "party"}
            id={@invoicing_entry.id}
            expanded={@toggle.expanded}
            corrections={@toggle.corrections}
            pro_forma={@toggle.pro_forma}
          />
        </div>
      </td>
    </tr>
    """
  end

  attr :id, :string, required: true
  attr :expanded, :boolean, required: true
  attr :corrections, :integer, required: true
  attr :pro_forma, :boolean, required: true

  # Beside the invoice's own link, as icons that leave the room to the party; on phones under the
  # link, in line with its text and named.
  defp documents_toggle(assigns) do
    assigns = assign(assigns, :label, documents_label(assigns.corrections, assigns.pro_forma))

    ~H"""
    <.button
      variant="unstyled"
      type="button"
      id={"#{@id}-toggle"}
      phx-click={JS.push("toggle-group", value: %{id: @id})}
      phx-hook="Tippy"
      data-tippy-content={@label}
      aria-expanded={to_string(@expanded)}
      class="flex shrink-0 items-center gap-1 text-sm text-grey-600 list-tiles:ml-11.5 list-tiles:w-full"
    >
      <span
        class={[
          "flex size-4 shrink-0 items-center justify-center transition-transform duration-200",
          @expanded && "rotate-90"
        ]}
        aria-hidden="true"
      >
        <Lucideicons.chevron_right class="size-3.5" />
      </span>
      <span class="flex items-center gap-1 list-tiles:hidden" aria-hidden="true">
        <Lucideicons.file_diff :if={@corrections > 0} class="size-4 shrink-0" />
        <span :if={@corrections > 1}>{@corrections}</span>
        <Lucideicons.file_clock :if={@pro_forma} class="size-4 shrink-0" />
      </span>
      <span class="list-table:sr-only">{@label}</span>
    </.button>
    """
  end

  defp documents_label(0, true), do: gettext("Pro forma")

  defp documents_label(count, false), do: ngettext("%{count} correction", "%{count} corrections", count)

  defp documents_label(count, true), do: documents_label(count, false) <> " · " <> documents_label(0, true)

  attr :invoice, :any, required: true, doc: "the invoice the document belongs to"

  attr :document, :any,
    required: true,
    doc: "the invoice as it was issued, one of its corrections, or a collective correction with a share in it"

  attr :amount, Money, required: true, doc: "what the document adds to the invoice"
  attr :projects, :map, required: true
  attr :columns, :list, required: true
  attr :return_to, :string, required: true

  # One document of a corrected invoice. The whole invoice is paid, skipped and assigned to a
  # project, so its documents show none of these, only what they are; a correction on its way to
  # KSeF says that instead.
  defp document_row(assigns) do
    %{invoice: invoice, document: document, return_to: return_to} = assigns
    correction? = document.id != invoice.id
    collective? = collective_correction?(invoice, document)

    # A collective correction already comes from KSeF, leaves the payment term of its invoices as it
    # is, and belongs to several of them, so it opens on a page of its own.
    assigns =
      assign(assigns,
        correction?: correction?,
        kind:
          cond do
            collective? -> gettext("Collective correction")
            correction? -> gettext("Correction")
            true -> gettext("Original invoice")
          end,
        status: if(correction? and not collective?, do: correction_status(document)),
        due_date: if(!collective?, do: document.due_date),
        navigate:
          if(collective?,
            do: Navigation.sales_invoice_show_path(document, return_to),
            else: Navigation.invoice_document_path(invoice, document.id, return_to)
          ),
        sales?: match?(%SalesInvoice{}, invoice)
      )

    # A collective correction stands under each of its invoices, so its id alone would repeat.
    ~H"""
    <tr id={"#{@invoice.id}-document-#{@document.id}"} class={mobile_row_styles(false)}>
      <td
        :for={column <- @columns}
        class={
          [
            "bg-white py-2",
            mobile_cell_styles(column),
            column == "project" && "in-data-[layout=sidebar]:max-[90rem]:hidden max-xl:hidden",
            column == "party" &&
              "rounded-l-md px-5 text-ellipsis max-xl:max-w-72 @max-[50rem]/entries:max-w-52",
            (column == "status" or String.ends_with?(column, "date")) && "max-xl:pr-3",
            String.ends_with?(column, "date") && "font-light",
            # A document lowering the invoice stays on the invoice's side of the ledger.
            column == "amount" && "rounded-r-md",
            column == "amount" && @sales? && "bg-teal-200! text-teal-800",
            column == "amount" && !@sales? && "bg-rust-200! text-rust-700"
          ]
        }
      >
        <div
          :if={column == "party"}
          class={["flex w-full items-center gap-1.5 *:min-w-0", party_width_styles(@projects)]}
        >
          <.icon name="hero-arrow-turn-down-right" class="size-3 shrink-0 text-grey-600" />
          <.link kind="unstyled" navigate={@navigate} class="hover:underline">
            <.party_cell_content
              party={document_number(@document)}
              phone_label={@kind}
              invoice_source_badge_variant={invoice_source_badge_variant(@document)}
            />
          </.link>
        </div>
        <.date_value
          :if={column == "issue_date" && @document.issue_date}
          date={@document.issue_date}
        />
        <.date_value :if={column == "due_date" && @due_date} date={@due_date} />
        <.render_cell
          :if={column == "status" && @status}
          column="status"
          status={@status}
          invoicing_entry={@document}
        />
        <span :if={column == "status" && !@status} class="text-sm text-grey-600">{@kind}</span>
        <div :if={column == "amount"} class="py-2 pr-5 text-right">
          {if(@correction? && Money.positive?(@amount), do: "+")}{@amount}
        </div>
      </td>
    </tr>
    """
  end

  # The margin scheme comes first, where the narrow column does not cut it. Like the amount, it is
  # the one after the corrections.
  defp description(%SalesInvoice{} = invoice) do
    items = Enum.map_join(invoice.sales_invoice_items, ", ", & &1.name)

    current =
      case invoice.latest_correction do
        %SalesInvoice{} = correction -> correction
        _none_or_not_loaded -> invoice
      end

    [MarginScheme.label(current.margin_scheme), items]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  defp correction_status(%SalesInvoice{} = correction), do: sales_invoice_status(correction, nil)
  defp correction_status(%CostInvoice{}), do: nil

  defp pro_forma(%SalesInvoice{pro_forma: pro_forma}), do: pro_forma
  defp pro_forma(%CostInvoice{}), do: nil

  # A correction in the invoice's own chain points at it; a collective one only shares in it.
  defp collective_correction?(%SalesInvoice{id: id}, %SalesInvoice{id: document_id, corrected_invoice_id: corrected_id}),
    do: document_id != id and corrected_id != id

  defp collective_correction?(%CostInvoice{}, _document), do: false

  defp correction_count(%SalesInvoice{corrections: corrections, collective_correction_shares: shares}),
    do: length(corrections) + length(shares)

  defp correction_count(%CostInvoice{correction_invoices: corrections}), do: length(corrections)

  # The documents of a corrected invoice, the newest first, each with what it adds to the invoice.
  defp documents(%{corrections: [], collective_correction_shares: []}), do: []
  defp documents(%{correction_invoices: []}), do: []

  # A sales correction states the invoice anew, so it adds the difference from the state before it;
  # a collective one adds the invoice's share.
  defp documents(%SalesInvoice{} = invoice) do
    corrections =
      for correction <- SalesInvoiceChain.annotate(invoice),
          do: {correction, amount_change(correction.reference_invoice.amount, correction.amount)}

    shares =
      for share <- invoice.collective_correction_shares,
          do: {share.correction, Money.new(invoice.effective_amount.currency, share.gross)}

    corrections =
      Enum.sort_by(corrections ++ shares, &elem(&1, 0), &SalesInvoiceChain.precedes?/2)

    Enum.reverse([{invoice, invoice.amount} | corrections])
  end

  # A correction of a cost states only the difference.
  defp documents(%CostInvoice{} = invoice),
    do: Enum.reverse([{invoice, invoice.amount} | Enum.map(invoice.correction_invoices, &{&1, &1.amount})])

  defp amount_change(%Money{currency: currency} = before, %Money{currency: currency} = amount),
    do: Money.sub!(amount, before)

  # A correction that changed the currency has no difference to state.
  defp amount_change(_before, amount), do: amount

  defp document_number(%SalesInvoice{invoice_number: number}), do: number
  defp document_number(%CostInvoice{invoice_identifier: identifier}), do: identifier

  defp draft?(%SalesInvoice{invoice_number: number}), do: is_nil(number)
  defp draft?(%struct{}), do: struct in [ProFormaInvoice, ExpectedInvoice, ExpectedTransaction]

  # The project column takes part of the room the party may use on wide screens.
  defp party_width_styles(nil), do: "max-w-[50vw] list-tiles:max-w-none"
  defp party_width_styles(_projects), do: "max-w-[50vw] list-tiles:max-w-none xl:max-w-[30vw]"

  # Below md each row becomes a tile: the party on the left, its description under it,
  # and on the right the amount beside the party and the first date beside the
  # description. Statuses and skip actions are left to the detail pages.
  defp mobile_row_styles(draft?) do
    [
      "list-tiles:grid list-tiles:grid-cols-[minmax(0,1fr)_auto] list-tiles:overflow-hidden list-tiles:rounded-lg list-tiles:bg-white",
      draft? && "list-tiles:border list-tiles:border-dashed list-tiles:border-grey-300"
    ]
  end

  defp mobile_cell_styles("party"),
    do:
      "list-tiles:col-start-1 list-tiles:row-span-2 list-tiles:row-start-1 list-tiles:max-w-none list-tiles:rounded-none list-tiles:border-0 list-tiles:pt-4 list-tiles:pb-4"

  defp mobile_cell_styles(column) when column in ["issue_date", "value_date"],
    do:
      "list-tiles:col-start-2 list-tiles:row-start-2 list-tiles:border-0 list-tiles:pt-0 list-tiles:pr-5 list-tiles:pb-4 list-tiles:pl-3 list-tiles:text-right list-tiles:text-sm list-tiles:text-grey-700"

  defp mobile_cell_styles("amount"),
    do:
      "list-tiles:col-start-2 list-tiles:row-start-1 list-tiles:-mb-2 list-tiles:rounded-none list-tiles:border-0 list-tiles:bg-transparent! list-tiles:pt-2 list-tiles:pb-0 list-tiles:pl-3 list-tiles:font-semibold"

  defp mobile_cell_styles(_status_or_second_date), do: "list-tiles:hidden"

  # An expectation has no projects of its own; its linked transaction carries them. A pro forma and
  # an expected invoice are not analysed; the invoice made from one is.
  defp render_cell(%{column: "project", invoicing_entry: %struct{}} = assigns)
       when struct in [ExpectedTransaction, ExpectedInvoice, ProFormaInvoice], do: ~H""

  defp render_cell(%{column: "project"} = assigns) do
    ~H"""
    <.live_component
      module={ProjectCell}
      id={"project-#{@invoicing_entry.__struct__ |> Module.split() |> List.last()}-#{@invoicing_entry.id}"}
      entry={@invoicing_entry}
      projects={@projects.projects}
      colors={@projects.colors}
      scope={@projects.scope}
      can_write={@projects.can_write}
      loaded_at={@projects_loaded_at}
    />
    """
  end

  # amount is differently rendered (has a background color that fills the cell)
  defp render_cell(%{column: "amount", invoicing_entry: %struct{}} = assigns)
       when struct in [ExpectedTransaction, ExpectedInvoice, ProFormaInvoice] do
    ~H"""
    <div class="relative py-2 pr-5 text-right">
      {@invoicing_entry.amount}
    </div>
    """
  end

  defp render_cell(%{column: "party", invoicing_entry: %ExpectedTransaction{}} = assigns) do
    ~H"""
    <.party_cell_content
      party={@invoicing_entry.counterparty_name}
      description={@invoicing_entry.description}
      expected_transaction={if(income_for_entry(@invoicing_entry), do: :income, else: :expense)}
      phone_label={@invoicing_entry.bank_account_id && gettext("Not booked yet")}
    />
    """
  end

  defp render_cell(%{column: "party", invoicing_entry: %ProFormaInvoice{} = pro_forma} = assigns) do
    assigns =
      assign(assigns,
        navigate: Navigation.pro_forma_show_path(pro_forma, assigns.return_to),
        description: Enum.map_join(pro_forma.items, ", ", & &1.name)
      )

    ~H"""
    <.link kind="unstyled" navigate={@navigate} class="hover:underline">
      <.party_cell_content
        party={@invoicing_entry.buyer_display_name_label}
        description={@description}
        invoice_source_badge_variant="pro_forma"
        phone_label={gettext("Pro forma")}
      />
    </.link>
    """
  end

  # Stands where a draft says "Draft version".
  defp render_cell(%{column: "status", invoicing_entry: %ProFormaInvoice{}} = assigns) do
    ~H"""
    <div
      id={"status-#{@invoicing_entry.id}"}
      phx-hook="Tippy"
      data-tippy-delay="1000"
      data-tippy-content={
        gettext("This is a pro forma — it does not go to KSeF and does not count as a sale.")
      }
      class="flex w-(--status-width) flex-row gap-2 overflow-hidden"
    >
      <div class="flex h-6 w-full items-center justify-center rounded-md bg-grey-200 px-2 text-caps-sm font-medium whitespace-nowrap text-grey-700 uppercase">
        {gettext("Pro forma")}
      </div>
    </div>
    """
  end

  defp render_cell(%{column: "party", invoicing_entry: %ExpectedInvoice{} = expected} = assigns) do
    assigns =
      assign(assigns,
        navigate: Navigation.expected_invoice_show_path(expected, assigns.return_to),
        description: Enum.map_join(expected.items, ", ", & &1.name)
      )

    ~H"""
    <.link kind="unstyled" navigate={@navigate} class="hover:underline">
      <.party_cell_content
        party={@invoicing_entry.buyer_display_name_label}
        description={@description}
        expected_transaction={:income}
        expected_label={gettext("Invoice forecast")}
        phone_label={expected_invoice_label(@invoicing_entry, @can_write_invoicing)}
      />
    </.link>
    """
  end

  defp render_cell(%{column: "due_date", invoicing_entry: %ExpectedInvoice{} = expected} = assigns) do
    assigns = assign(assigns, :value, Date.add(expected.issue_date, expected.payment_days))

    ~H"""
    <.date_value date={@value} />
    """
  end

  defp render_cell(%{column: "status", invoicing_entry: %ExpectedInvoice{}} = assigns) do
    ~H"""
    <.link
      :if={@can_write_invoicing and Recurrence.due?(@invoicing_entry)}
      id={"issue-#{@invoicing_entry.id}"}
      kind="unstyled"
      navigate={Navigation.expected_invoice_show_path(@invoicing_entry, @return_to)}
      class="flex h-6 w-(--status-width) items-center justify-center rounded-md bg-teal-700 px-2 text-caps-sm font-medium whitespace-nowrap text-white uppercase transition-colors duration-150 ease-out hover:bg-teal-800"
    >
      {pgettext("expected invoice", "Issue")}
    </.link>
    <.forecast_pill
      :if={not (@can_write_invoicing and Recurrence.due?(@invoicing_entry))}
      id={@invoicing_entry.id}
      label={expected_invoice_label(@invoicing_entry, @can_write_invoicing)}
      tooltip={
        gettext("This is an invoice forecast — it has not been issued and does not count as a sale.")
      }
    />
    """
  end

  defp render_cell(%{column: "status", invoicing_entry: %ExpectedTransaction{bank_account_id: id}} = assigns)
       when id != nil do
    ~H"""
    <.forecast_pill
      id={@invoicing_entry.id}
      label={gettext("Not booked yet")}
      tooltip={
        gettext(
          "The bank has not booked this transaction yet. Once it does, the booked one shows here instead."
        )
      }
    />
    """
  end

  defp render_cell(%{column: "status", invoicing_entry: %ExpectedTransaction{}} = assigns) do
    ~H"""
    <.forecast_pill
      id={@invoicing_entry.id}
      tooltip={gettext("Expected transaction — not included in the bank balance.")}
    />
    """
  end

  defp render_cell(%{column: "booking_date", invoicing_entry: %ExpectedTransaction{bank_account_id: id}} = assigns)
       when id != nil, do: ~H""

  defp render_cell(%{column: column, invoicing_entry: %ExpectedTransaction{}} = assigns)
       when column in ["value_date", "booking_date"] do
    ~H"""
    <.date_value date={@invoicing_entry.date} />
    """
  end

  defp render_cell(%{column: "amount", invoicing_entry: %Transaction{} = transaction} = assigns) do
    amount = transaction.signed_amount

    assigns = assign(assigns, :amount, amount)

    ~H"""
    <div class="relative py-2 pr-5 text-right">
      {@amount}
    </div>
    """
  end

  defp render_cell(%{column: "amount", invoicing_entry: %SalesInvoice{} = invoice} = assigns) do
    assigns =
      assign(assigns, amount: invoice.effective_amount, partly_paid?: partly_paid?(assigns))

    ~H"""
    <div class="relative py-2 pr-5 text-right">
      <span class={[@partly_paid? && "list-tiles:hidden"]}>{@amount}</span>
      <.amount_left
        :if={@partly_paid?}
        invoice={@invoicing_entry}
        amount={@invoicing_entry.outstanding_amount}
      />
    </div>
    """
  end

  defp render_cell(%{column: "amount", invoicing_entry: %CostInvoice{} = invoice} = assigns) do
    is_fresh =
      invoice.transactions == [] &&
        DateTime.after?(
          invoice.inserted_at,
          DateTime.shift(DateTime.utc_now(), minute: -2)
        )

    assigns =
      assign(assigns,
        is_fresh: is_fresh,
        amount: invoice.effective_amount,
        partly_paid?: partly_paid?(assigns)
      )

    ~H"""
    <div class="relative py-2 pr-5 text-right">
      <span class={[@partly_paid? && "list-tiles:hidden"]}>{@amount}</span>
      <%!-- With the minus of the costs in this list. --%>
      <.amount_left
        :if={@partly_paid?}
        invoice={@invoicing_entry}
        amount={Money.negate!(@invoicing_entry.outstanding_amount)}
      />

      <%= if @is_fresh do %>
        <span
          id={"amount-fresh-#{@invoicing_entry.id}"}
          phx-hook="Tippy"
          data-tippy-delay="10"
          data-tippy-content={gettext("This document has just been added!")}
          class="absolute top-[-10px] right-[-4px] flex size-3"
        >
          <span class="absolute inline-flex size-full rounded-full bg-teal-800 opacity-75 motion-safe:animate-ping"></span>
          <span class="relative inline-flex size-3 rounded-full bg-teal-800"></span>
        </span>
      <% end %>
    </div>
    """
  end

  # Without a bank nothing is matched: an invoice is marked as paid by hand (Figma "Status buttony",
  # Type=Do oznaczenia, Opłacona and Nieopłacona). A member who cannot change it sees only the status.
  defp render_cell(
         %{
           column: "status",
           status: status,
           bank_connected: false,
           can_write_invoicing: false,
           invoicing_entry: %struct{}
         } = assigns
       )
       when status in ["skipped", "unmatched"] and struct in [CostInvoice, SalesInvoice] do
    assigns =
      assign(assigns, paid?: status == "skipped", refund?: refund?(assigns.invoicing_entry))

    ~H"""
    <div
      id={"#{@invoicing_entry.id}-container"}
      phx-hook="Tippy"
      data-tippy-delay="1000"
      data-tippy-content={
        if(@paid?, do: InvoicePage.skipped_text(false, @refund?), else: InvoicePage.no_bank_text())
      }
      class="flex w-(--status-width) flex-row gap-2 overflow-hidden"
    >
      <div
        id={"#{@invoicing_entry.id}-label"}
        class={[
          "flex h-6 w-full items-center rounded-md px-2 text-caps-sm font-medium whitespace-nowrap uppercase",
          if(@paid?,
            do: "justify-between bg-moss-200 text-moss-700",
            else: "justify-center bg-grey-200 text-grey-700"
          )
        ]}
      >
        <%= if @paid? do %>
          {settled_label(@refund?)}
          <.icon name="hero-check-micro" class="size-4" />
        <% else %>
          {if(@refund?, do: gettext("Refund"), else: pgettext("issued invoice", "Unpaid"))}
        <% end %>
      </div>
    </div>
    """
  end

  defp render_cell(%{column: "status", status: "skipped", bank_connected: false, invoicing_entry: %struct{}} = assigns)
       when struct in [CostInvoice, SalesInvoice] do
    refund? = refund?(assigns.invoicing_entry)

    assigns =
      assign(assigns, refund?: refund?, undo_label: InvoicePage.undo_label(false, refund?))

    ~H"""
    <div
      id={"#{@invoicing_entry.id}-container"}
      phx-hook="Tippy"
      data-tippy-delay="1000"
      data-tippy-content={InvoicePage.skipped_text(false, @refund?)}
      class="flex w-(--status-width) flex-row gap-2 overflow-hidden"
    >
      <div
        id={"#{@invoicing_entry.id}-label"}
        class="flex h-6 flex-1 items-center justify-center rounded-md bg-moss-200 px-1 text-caps-sm font-medium whitespace-nowrap text-moss-700 uppercase"
      >
        {settled_label(@refund?)}
      </div>
      <.status_button
        id={"#{@invoicing_entry.id}-button"}
        phx-click="toggle-skip-invoicing"
        phx-value-id={@invoicing_entry.id}
        phx-value-type={invoice_type(@invoicing_entry)}
        icon="hero-arrow-uturn-left-micro"
        class="w-10! shrink-0"
        aria-label={@undo_label}
        title={@undo_label}
      />
    </div>
    """
  end

  defp render_cell(
         %{
           column: "status",
           status: "unmatched",
           bank_connected: false,
           can_write_invoicing: true,
           invoicing_entry: %struct{}
         } = assigns
       )
       when struct in [CostInvoice, SalesInvoice] do
    ~H"""
    <div
      id={"#{@invoicing_entry.id}-container"}
      phx-hook="Tippy"
      data-tippy-delay="1000"
      data-tippy-content={InvoicePage.no_bank_text()}
      class="flex w-(--status-width) flex-row gap-2 overflow-hidden"
    >
      <.status_button
        id={"#{@invoicing_entry.id}-button"}
        phx-click="toggle-skip-invoicing"
        phx-value-id={@invoicing_entry.id}
        phx-value-type={invoice_type(@invoicing_entry)}
        label={InvoicePage.skip_label(false, refund?(@invoicing_entry))}
        class="w-full! text-caps-sm! font-medium whitespace-nowrap"
      />
    </div>
    """
  end

  # status cell is rendered differently (has a button)
  defp render_cell(%{column: "status", status: "skipped"} = assigns) do
    ~H"""
    <div
      id={"#{@invoicing_entry.id}-container"}
      phx-hook="Tippy"
      data-tippy-delay="1000"
      data-tippy-content={
        case @invoicing_entry do
          %Transaction{} ->
            gettext("The transaction has been skipped. Invoices will not be assigned to it")

          _ ->
            gettext("The document has been skipped. Transactions will not be assigned to it")
        end
      }
      class="flex w-(--status-width) flex-row gap-2 overflow-hidden"
    >
      <%!-- The label and the undo button share the status width evenly. --%>
      <div
        id={"#{@invoicing_entry.id}-label"}
        class="flex h-6 flex-1 flex-row items-center justify-center rounded-md bg-moss-200 p-2 text-moss-700 transition-[opacity,background-color,color] duration-200 ease-out"
      >
        <.icon
          name={
            case @invoicing_entry do
              %Transaction{} ->
                "hero-credit-card-mini"

              _ ->
                "hero-document-text-solid"
            end
          }
          class="size-4"
        />
      </div>
      <.status_button
        :if={@can_write_invoicing}
        id={"#{@invoicing_entry.id}-button"}
        phx-click="toggle-skip-invoicing"
        phx-value-id={@invoicing_entry.id}
        phx-value-type={
          case @invoicing_entry do
            %Transaction{} -> "transaction"
            %CostInvoice{} -> "cost_invoice"
            %SalesInvoice{} -> "sales_invoice"
          end
        }
        icon="hero-arrow-uturn-left-micro"
        class="flex-1 transition-[opacity,background-color,color,scale] duration-200 ease-out"
      />
    </div>
    """
  end

  defp render_cell(%{column: "status", status: "ksef_sending"} = assigns) do
    ~H"""
    <div
      id={"status-#{@invoicing_entry.id}"}
      phx-hook="Tippy"
      data-tippy-delay="1000"
      data-tippy-content={gettext("The invoice is being sent to KSeF. Please wait for confirmation.")}
      class="flex w-(--status-width) flex-row gap-2 overflow-hidden"
    >
      <div class="flex h-6 w-full items-center justify-center px-2 text-caps-sm font-medium whitespace-nowrap text-grey-700 uppercase">
        {gettext("Sending...")}
      </div>
    </div>
    """
  end

  defp render_cell(%{column: "status", status: "ksef_failed"} = assigns) do
    ~H"""
    <div
      id={"status-#{@invoicing_entry.id}"}
      phx-hook="Tippy"
      data-tippy-delay="1000"
      data-tippy-content={
        gettext(
          "Sending the invoice to KSeF failed. Our team has been notified and is working on a fix."
        )
      }
      class="flex w-(--status-width) flex-row gap-2 overflow-hidden"
    >
      <div class="flex h-6 w-full items-center justify-center rounded-md bg-brick-700 px-2 text-caps-sm font-medium whitespace-nowrap text-brick-100 uppercase">
        {gettext("Sending error")}
      </div>
    </div>
    """
  end

  # A transaction that paid an invoice tells which one and why, and lets it be corrected.
  defp render_cell(
         %{
           column: "status",
           status: "matched",
           scope: %{},
           invoicing_entry: %Transaction{cost_invoices: cost, sales_invoices: sales}
         } = assigns
       )
       when cost != [] or sales != [] do
    ~H"""
    <.live_component
      module={MatchCell}
      id={"match-#{@invoicing_entry.id}"}
      entry={@invoicing_entry}
      scope={@scope}
      can_write={@can_write_invoicing}
      return_to={@return_to}
    />
    """
  end

  defp render_cell(%{column: "status", status: "matched"} = assigns) do
    match_tooltip =
      case assigns.invoicing_entry do
        %Transaction{cost_invoices: [], sales_invoices: []} ->
          nil

        %SalesInvoice{is_settled_by_advances: true} ->
          gettext("The advances covered the full amount, so nothing is left to pay.")

        %CostInvoice{transactions: []} = invoice ->
          gettext("According to the invoice, %{amount} was paid before it was issued.",
            amount: Money.abs(invoice.effective_amount)
          )

        _ ->
          gettext(
            "The transaction and the document were matched - this means the invoice is paid and ready to be booked."
          )
      end

    assigns = assign(assigns, :match_tooltip, match_tooltip)

    ~H"""
    <div
      id={"status-#{@invoicing_entry.id}"}
      phx-hook={if @match_tooltip, do: "Tippy"}
      data-tippy-delay={if @match_tooltip, do: "1000"}
      data-tippy-content={@match_tooltip}
      class="flex w-(--status-width) flex-row gap-2 overflow-hidden"
    >
      <div class="flex h-6 w-full items-center justify-between rounded-md bg-moss-200 px-2 text-caps-sm font-medium text-moss-700 uppercase transition-[opacity,background-color,color] duration-200 ease-out">
        {gettext("Complete")}
        <.icon name="hero-check-micro" class="size-4" />
      </div>
    </div>
    """
  end

  defp render_cell(%{column: "status", status: "draft"} = assigns) do
    ~H"""
    <div
      id={"status-#{@invoicing_entry.id}"}
      phx-hook="Tippy"
      data-tippy-delay="1000"
      data-tippy-content={gettext("This is a draft invoice — the document has not been issued yet.")}
      class="flex w-(--status-width) flex-row gap-2 overflow-hidden"
    >
      <%!-- A neutral pill: a draft is on no side of the books yet. --%>
      <div class="flex h-6 w-full items-center justify-center rounded-md bg-grey-200 px-2 text-caps-sm font-medium whitespace-nowrap text-grey-700 uppercase">
        {gettext("Draft version")}
      </div>
    </div>
    """
  end

  defp render_cell(%{column: "status", status: "partly_paid"} = assigns) do
    ~H"""
    <div
      id={"status-#{@invoicing_entry.id}"}
      phx-hook="Tippy"
      data-tippy-delay="1000"
      data-tippy-content={
        gettext("%{left} of %{total} is left to pay.",
          left: @invoicing_entry.outstanding_amount,
          total: InvoicePage.whole_amount(@invoicing_entry)
        )
      }
      class="flex w-max min-w-(--status-width) flex-row"
    >
      <%!-- Not in capitals like the other statuses: it carries an amount. --%>
      <div class="flex h-6 w-full items-center justify-between gap-1 rounded-md bg-amber-200 px-2 text-xs font-medium whitespace-nowrap text-amber-700 tabular-nums">
        {pgettext("invoice status", "%{amount} left",
          amount: InvoicePage.short_amount(@invoicing_entry.outstanding_amount)
        )}
        <InvoicePage.paid_ring invoice={@invoicing_entry} />
      </div>
    </div>
    """
  end

  # A member who does not see matching sees no status of an issued invoice.
  defp render_cell(%{column: "status", status: nil} = assigns), do: ~H""

  defp render_cell(%{column: "status", status: "unmatched"} = assigns) do
    ~H"""
    <div
      id={"#{@invoicing_entry.id}-container"}
      phx-hook="Tippy"
      data-tippy-delay="1000"
      data-tippy-content={
        case @invoicing_entry do
          %Transaction{} ->
            gettext(
              "We synchronized transactions from your account - this means a document should be assigned to the expense. "
            )

          _ ->
            gettext(
              "You added a file containing a cost invoice. To confirm it has been paid, we will assign the matching transaction from your account - or click 'skip' to indicate it was paid another way (e.g. in cash)"
            )
        end
      }
      class="flex w-(--status-width) flex-row gap-2 overflow-hidden"
    >
      <div
        id={"#{@invoicing_entry.id}-label"}
        class={[
          "flex h-6 flex-row items-center justify-center rounded-md p-2 transition-[opacity,background-color,color] duration-200 ease-out",
          @can_write_invoicing && "w-10",
          !@can_write_invoicing && "w-full",
          case @invoicing_entry do
            %Transaction{} -> "bg-brick-200 text-brick-700"
            _ -> "bg-grey-200 text-grey-700"
          end
        ]}
      >
        <.icon
          name={
            case @invoicing_entry do
              %Transaction{} ->
                "hero-credit-card-mini"

              _ ->
                "hero-document-text-solid"
            end
          }
          class="size-4"
        />
      </div>
      <.status_button
        :if={@can_write_invoicing}
        id={"#{@invoicing_entry.id}-button"}
        phx-click="toggle-skip-invoicing"
        phx-value-id={@invoicing_entry.id}
        phx-value-type={
          case @invoicing_entry do
            %Transaction{} -> "transaction"
            %CostInvoice{} -> "cost_invoice"
            %SalesInvoice{} -> "sales_invoice"
          end
        }
        label={gettext("Skip")}
        class="text-caps-sm! font-semibold transition-[opacity,background-color,color,scale] duration-200 ease-out"
      />
    </div>
    """

    # rest of the cells are rendered more or less in the same way
  end

  defp render_cell(%{column: "status", matching_visible: false, invoicing_entry: %SalesInvoice{} = invoice} = assigns) do
    assigns = assign(assigns, :status, sales_invoice_status(invoice, nil))

    ~H"""
    <.render_cell column={@column} status={@status} invoicing_entry={@invoicing_entry} />
    """
  end

  defp render_cell(%{column: "status"} = assigns) do
    status =
      if paid_without_bank?(assigns),
        do: "matched",
        else: status_for_entry(assigns.invoicing_entry)

    assigns = assign(assigns, :status, status)

    ~H"""
    <.render_cell
      column={@column}
      status={@status}
      invoicing_entry={@invoicing_entry}
      can_write_invoicing={@can_write_invoicing}
      bank_connected={@bank_connected}
      scope={@scope}
      return_to={@return_to}
    />
    """
  end

  defp render_cell(%{column: "SKIPPED"} = assigns) do
    ~H"""
    <span class="text-grey-700 opacity-50">
      &nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;-
    </span>
    """
  end

  defp render_cell(%{invoicing_entry: %Transaction{}, column: "issue_date"} = assigns),
    do: assigns |> assign(:column, "booking_date") |> render_cell()

  defp render_cell(%{invoicing_entry: %Transaction{}, column: "due_date"} = assigns),
    do: assigns |> assign(:column, "SKIPPED") |> render_cell()

  defp render_cell(%{invoicing_entry: %CostInvoice{} = invoice, column: "due_date"} = assigns) do
    assigns = assign(assigns, :value, invoice.effective_due_date)

    ~H"""
    <.date_value :if={@value} date={@value} />
    """
  end

  defp render_cell(%{invoicing_entry: %SalesInvoice{is_paid_on_issue: true}, column: "due_date"} = assigns) do
    ~H"""
    {gettext("Paid")}
    """
  end

  defp render_cell(%{invoicing_entry: %SalesInvoice{is_paid_advance_correction: true}, column: "due_date"} = assigns) do
    ~H"""
    {gettext("Paid")}
    """
  end

  # A skipped invoice keeps its term. The skip is a forbidden field for a member without matching.
  defp render_cell(
         %{invoicing_entry: %SalesInvoice{is_settled_by_advances: true, skip_invoicing: skipped}, column: "due_date"} =
           assigns
       )
       when skipped != true do
    ~H"""
    <%!-- Two lines where the date columns are narrow, like the counterparty beside it. --%>
    <span class="block list-table:max-xl:whitespace-normal">{gettext("Paid by advances")}</span>
    """
  end

  defp render_cell(%{invoicing_entry: %SalesInvoice{} = invoice, column: "due_date"} = assigns) do
    assigns = assign(assigns, :value, invoice.effective_due_date)

    ~H"""
    <.date_value :if={@value} date={@value} />
    """
  end

  defp render_cell(%{invoicing_entry: %Transaction{} = transaction, column: "party"} = assigns) do
    party = transaction.counterparty_display_name

    assigns =
      assigns
      |> assign(:party, party)
      |> assign(:bank_badge, Map.get(transaction, :bank_account))
      |> assign(:invoice_source_badge_variant, nil)
      |> assign(:description, transaction.remittance_information_unstructured)
      |> assign(
        :navigate,
        Navigation.transaction_show_path(transaction, Map.get(assigns, :return_to))
      )

    ~H"<.render_cell
  party={@party}
  navigate={@navigate}
  description={@description}
  bank_badge={@bank_badge}
  invoice_source_badge_variant={@invoice_source_badge_variant}
  column={@column}
/>"
  end

  defp render_cell(%{invoicing_entry: %CostInvoice{} = invoice, column: "party"} = assigns) do
    assigns =
      assigns
      |> assign(:party, invoice.effective_seller_display_name || invoice.seller)
      |> assign(:bank_badge, nil)
      |> assign(:invoice_source_badge_variant, invoice_source_badge_variant(invoice))
      |> assign(:description, invoice.description)
      |> assign(
        :navigate,
        Navigation.cost_invoice_show_path(invoice, Map.get(assigns, :return_to))
      )
      |> assign(:paid_label, paid_label(assigns))

    ~H"<.render_cell
  paid_label={@paid_label}
  party={@party}
  navigate={@navigate}
  description={@description}
  bank_badge={@bank_badge}
  invoice_source_badge_variant={@invoice_source_badge_variant}
  column={@column}
/>"
  end

  defp render_cell(%{invoicing_entry: %SalesInvoice{} = invoice, column: "party"} = assigns) do
    party = get_sales_invoice_buyer_name(invoice)

    assigns =
      assigns
      |> assign(:party, party)
      |> assign(:bank_badge, nil)
      |> assign(:invoice_source_badge_variant, invoice_source_badge_variant(invoice))
      |> assign(
        :description,
        case {
          party,
          description(invoice)
        } do
          {"", ""} -> gettext("draft sales invoice")
          {_party, ""} -> ""
          {_party, description} -> description
        end
      )
      |> assign(
        :navigate,
        Navigation.sales_invoice_show_path(invoice, Map.get(assigns, :return_to))
      )
      |> assign(:paid_label, paid_label(assigns))

    ~H"<.render_cell
  paid_label={@paid_label}
  party={@party}
  navigate={@navigate}
  description={@description}
  bank_badge={@bank_badge}
  invoice_source_badge_variant={@invoice_source_badge_variant}
  column={@column}
/>"
  end

  defp render_cell(
         %{navigate: nil, party: _, description: _, bank_badge: _, invoice_source_badge_variant: _, column: "party"} =
           assigns
       ) do
    assigns = assign_new(assigns, :paid_label, fn -> nil end)

    ~H"""
    <.party_cell_content
      paid_label={@paid_label}
      party={@party}
      description={@description}
      bank_badge={@bank_badge}
      invoice_source_badge_variant={@invoice_source_badge_variant}
    />
    """
  end

  defp render_cell(
         %{navigate: _, party: _, description: _, bank_badge: _, invoice_source_badge_variant: _, column: "party"} =
           assigns
       ) do
    assigns = assign_new(assigns, :paid_label, fn -> nil end)

    ~H"""
    <.link kind="unstyled" navigate={@navigate} class="hover:underline">
      <.party_cell_content
        paid_label={@paid_label}
        party={@party}
        description={@description}
        bank_badge={@bank_badge}
        invoice_source_badge_variant={@invoice_source_badge_variant}
      />
    </.link>
    """
  end

  defp render_cell(%{invoicing_entry: %module{} = invoice, column: "issue_date"} = assigns)
       when module in [CostInvoice, SalesInvoice] do
    assigns = assign(assigns, value: invoice.issue_date, partly_paid?: partly_paid?(assigns))

    ~H"""
    <span class={[@partly_paid? && "list-tiles:hidden"]}>
      <.date_value :if={@value} date={@value} />
    </span>
    <%!-- Finishes the amount left above it on a phone tile. --%>
    <span :if={@partly_paid?} class="list-table:hidden">
      {gettext("left of %{total}",
        total: InvoicePage.short_amount(InvoicePage.whole_amount(@invoicing_entry))
      )}
    </span>
    """
  end

  # plain render (fallback)
  defp render_cell(%{invoicing_entry: invoicing_entry, column: column} = assigns) do
    # Use existing atoms to avoid atom exhaustion
    value = get_in(invoicing_entry, [Access.key!(String.to_existing_atom(column))])

    assigns = assign(assigns, :value, value)

    ~H"""
    <%= if match?(%Date{}, @value) do %>
      <.date_value date={@value} />
    <% else %>
      {@value}
    <% end %>
    """
  end

  attr :invoice, :any, required: true
  attr :amount, Money, required: true

  # A phone tile has no status, so what is left takes the place of the whole amount.
  defp amount_left(assigns) do
    ~H"""
    <span class="flex items-center justify-end gap-1.5 text-amber-700 list-table:hidden">
      <InvoicePage.paid_ring invoice={@invoice} />
      {@amount}
    </span>
    """
  end

  # Whether to show what is left to pay; hidden from a member who does not see matching.
  defp partly_paid?(assigns),
    do: assigns[:matching_visible] == true and status_for_entry(assigns.invoicing_entry) == "partly_paid"

  attr :date, Date, required: true

  # From md to xl the date columns are narrow and the month separators name the month and
  # year, so a date shows only its day and short month, e.g. "9 lis". Wider, and on phones,
  # where the date sits alone under the amount, it is written out whole.
  defp date_value(assigns) do
    ~H"""
    <span class="xl:hidden list-tiles:hidden">{Firmowid.Cldr.Date.to_string!(@date, format: "d MMM")}</span>
    <span class="list-table:max-xl:hidden">{@date}</span>
    """
  end

  # "Mark as paid" stands only in the list of invoices of a company without a bank, for those who may
  # use it.
  defp wide_status?(assigns) do
    not assigns.bank_connected and assigns.can_write_invoicing and assigns.matching_visible and
      "due_date" in columns(assigns.mode, assigns.projects)
  end

  # Phones hide the status column, so an invoice marked as paid says it before its description.
  defp paid_label(%{bank_connected: false, matching_visible: true, invoicing_entry: %{skip_invoicing: true} = invoice}),
    do: invoice |> refund?() |> settled_label()

  defp paid_label(%{matching_visible: true} = assigns), do: if(paid_without_bank?(assigns), do: settled_label(false))

  defp paid_label(_assigns), do: nil

  # Without a bank no transfer is to be matched, so what was paid before the issue needs nothing more.
  defp paid_without_bank?(%{bank_connected: false, invoicing_entry: %CostInvoice{skip_invoicing: false} = invoice}),
    do: InvoicePage.paid_before_issue?(invoice)

  defp paid_without_bank?(_assigns), do: false

  # The status of an invoice settled by hand. The page says "Refund settled", which the column has no
  # room for, so a refund takes the word the page puts beside its amount.
  defp settled_label(true = _refund?), do: pgettext("invoice amount", "Refunded")
  defp settled_label(false), do: pgettext("issued invoice", "Paid")

  # The seller refunds a cost invoice with a positive amount: mostly a correction.
  defp refund?(%CostInvoice{effective_amount: amount}), do: Money.positive?(amount)
  defp refund?(%SalesInvoice{}), do: false

  defp invoice_type(%CostInvoice{}), do: "cost_invoice"
  defp invoice_type(%SalesInvoice{}), do: "sales_invoice"

  defp status_for_entry(%Transaction{reconciliation_status: :pending}), do: "unmatched"

  defp status_for_entry(%Transaction{reconciliation_status: status}) when status in [:matched, :skipped],
    do: Atom.to_string(status)

  # A sales invoice is also paid by an expected transaction or on issue, which its status counts.
  defp status_for_entry(%SalesInvoice{reconciliation_status: :skipped}), do: "skipped"

  defp status_for_entry(%SalesInvoice{reconciliation_status: :matched} = invoice),
    do: sales_invoice_status(invoice, "matched")

  defp status_for_entry(%SalesInvoice{transactions: [_ | _]} = invoice), do: sales_invoice_status(invoice, "partly_paid")

  defp status_for_entry(%SalesInvoice{} = invoice), do: sales_invoice_status(invoice, "unmatched")

  defp status_for_entry(%{skip_invoicing: true}), do: "skipped"

  defp status_for_entry(%CostInvoice{reconciliation_status: :matched}), do: "matched"

  defp status_for_entry(%CostInvoice{} = invoice),
    do: if(InvoicePage.partly_paid?(invoice), do: "partly_paid", else: "unmatched")

  defp status_for_entry(_), do: "unmatched"

  defp sales_invoice_status(invoice, issued_status) do
    submission_info = SubmissionInfo.for_invoice(invoice)

    cond do
      is_nil(invoice.invoice_number) -> "draft"
      SubmissionInfo.submitting?(submission_info) -> "ksef_sending"
      SubmissionInfo.failed?(submission_info) -> "ksef_failed"
      true -> issued_status
    end
  end

  attr :group, TransactionGroup, required: true
  attr :columns, :list, required: true
  attr :return_to, :string, default: nil
  attr :can_write_invoicing, :boolean, default: true
  attr :matching_visible, :boolean, default: true
  attr :bank_connected, :boolean, default: true
  attr :scope, :any, default: nil

  attr :projects, :map,
    default: nil,
    doc: "project column settings (`projects`, `colors`, `scope`, `can_write`), or nil to hide it"

  attr :projects_loaded_at, :integer,
    default: nil,
    doc: "changes with every reload of the list, so the rows on screen read their projects again"

  attr :expanded_group_ids, :any, required: true

  defp group_row(assigns) do
    assigns =
      assigns
      |> assign(:bank_badges, bank_badges_for_group(assigns.group))
      |> assign(:expanded, MapSet.member?(assigns.expanded_group_ids, assigns.group.id))

    ~H"""
    <tr
      id={"#{@group.id}-row"}
      class={["cursor-pointer", mobile_row_styles(false)]}
      phx-click={JS.push("toggle-group", value: %{id: @group.id})}
    >
      <td
        :for={column <- @columns}
        class={[
          "bg-white py-2",
          mobile_cell_styles(column),
          column == "project" && "pr-6 in-data-[layout=sidebar]:max-[90rem]:hidden max-xl:hidden",
          column == "party" &&
            "rounded-l-md px-5 text-ellipsis max-xl:max-w-72 @max-[50rem]/entries:max-w-52",
          (column == "status" or String.ends_with?(column, "date")) && "max-xl:pr-3",
          String.ends_with?(column, "date") && "font-light",
          column == "amount" && "rounded-r-md",
          column == "amount" && Decimal.gte?(@group.total, 0) && "bg-teal-200! text-teal-800",
          column == "amount" && Decimal.lt?(@group.total, 0) && "bg-rust-200! text-rust-700"
        ]}
      >
        <div class={[
          column == "party" && party_width_styles(@projects),
          column not in ["party", "amount"] && "w-full truncate"
        ]}>
          <%= if column == "party" do %>
            <div class="flex min-w-0 items-center gap-2.5">
              <.bank_badge
                :for={bank_badge <- @bank_badges}
                bank={bank_badge}
                size="mini"
                class="shrink-0"
              />
              <%!-- A real button, so the group also opens from the keyboard. Only the name
                   gives way to the width; the chevron and the count stay in sight. --%>
              <.button
                variant="unstyled"
                type="button"
                id={"#{@group.id}-toggle"}
                phx-click={JS.push("toggle-group", value: %{id: @group.id})}
                aria-expanded={to_string(@expanded)}
                class="flex min-w-0 flex-1 items-center gap-1.5 text-left @max-[50rem]/entries:flex-wrap @max-[50rem]/entries:gap-y-0 list-tiles:flex-wrap list-tiles:gap-y-0"
              >
                <span class="min-w-0 truncate">{@group.party}</span>
                <span
                  id={"chevron-#{@group.id}"}
                  class={[
                    "flex size-4 shrink-0 items-center justify-center transition-transform duration-200",
                    @expanded && "rotate-90"
                  ]}
                  aria-hidden="true"
                >
                  <.icon name="hero-chevron-right" class="size-3" />
                </span>
                <span class="shrink-0 text-sm whitespace-nowrap text-grey-700 opacity-50">
                  {pluralize_transaction_count(@group.count)}
                </span>
              </.button>
            </div>
          <% else %>
            <.render_group_cell
              column={column}
              group={@group}
              columns={@columns}
              can_write_invoicing={@can_write_invoicing}
            />
          <% end %>
        </div>
      </td>
    </tr>
    <%!-- A closed group has no rows at all, so none can stay on screen behind its chevron. --%>
    <%= if @expanded do %>
      <%= for transaction <- @group.transactions do %>
        <tr id={"#{@group.id}-#{transaction.id}"} class={mobile_row_styles(false)}>
          <td
            :for={column <- @columns}
            class={[
              "bg-white py-2",
              mobile_cell_styles(column),
              column == "project" && "pr-6 in-data-[layout=sidebar]:max-[90rem]:hidden max-xl:hidden",
              column == "party" &&
                "rounded-l-md px-5 text-ellipsis max-xl:max-w-72 @max-[50rem]/entries:max-w-52",
              (column == "status" or String.ends_with?(column, "date")) && "max-xl:pr-3",
              String.ends_with?(column, "date") && "font-light",
              column == "amount" && "rounded-r-md",
              column == "amount" && transaction.direction == :income &&
                "bg-teal-200! text-teal-800",
              column == "amount" && transaction.direction != :income &&
                "bg-rust-200! text-rust-700"
            ]}
          >
            <div class={[
              column == "party" && party_width_styles(@projects),
              column != "amount" && "w-full truncate"
            ]}>
              <%= if column == "party" do %>
                <div class="flex items-center gap-2">
                  <.icon
                    name="hero-arrow-turn-down-right"
                    class="size-3 shrink-0 text-grey-700 opacity-50"
                  />
                  <.render_cell
                    projects={@projects}
                    projects_loaded_at={@projects_loaded_at}
                    column={column}
                    invoicing_entry={transaction}
                    return_to={@return_to}
                    can_write_invoicing={@can_write_invoicing}
                    matching_visible={@matching_visible}
                    bank_connected={@bank_connected}
                    scope={@scope}
                  />
                </div>
              <% else %>
                <.render_cell
                  projects={@projects}
                  projects_loaded_at={@projects_loaded_at}
                  column={column}
                  invoicing_entry={transaction}
                  return_to={@return_to}
                  can_write_invoicing={@can_write_invoicing}
                  matching_visible={@matching_visible}
                  bank_connected={@bank_connected}
                  scope={@scope}
                />
              <% end %>
            </div>
          </td>
        </tr>
      <% end %>
    <% end %>
    """
  end

  defp render_group_cell(%{column: "amount"} = assigns) do
    ~H"""
    <div class="relative py-2 pr-5 text-right">
      {Money.new(@group.currency, @group.total)}
    </div>
    """
  end

  # Each date column names the latest date of its own kind among the group's transactions.
  defp render_group_cell(%{column: "value_date"} = assigns) do
    ~H"""
    <.date_value date={@group.value_date} />
    """
  end

  defp render_group_cell(%{column: "booking_date"} = assigns) do
    ~H"""
    <.date_value date={@group.date} />
    """
  end

  defp render_group_cell(%{column: column} = assigns) when column in ["issue_date", "due_date", "project"] do
    ~H"""
    """
  end

  # A group holds only transactions still waiting to be matched, so skipping its button
  # skips them all, and each one then shows as its own row with its undo button.
  defp render_group_cell(%{column: "status"} = assigns) do
    ~H"""
    <div class="flex w-(--status-width) flex-row gap-2 overflow-hidden">
      <div class="flex h-6 w-10 flex-row items-center justify-center rounded-md bg-brick-200 p-2 text-xs text-brick-700">
        <.icon name="hero-credit-card-mini" class="size-4" />
      </div>
      <.status_button
        :if={@can_write_invoicing}
        id={"#{@group.id}-button"}
        phx-click={
          JS.push("toggle-skip-invoicing-group",
            value: %{transaction_ids: Enum.map(@group.transactions, & &1.id)}
          )
        }
        label={gettext("Skip")}
        class="transition-[opacity,background-color,color,scale] duration-200 ease-out"
      />
    </div>
    """
  end

  defp render_group_cell(assigns) do
    ~H"""
    """
  end

  attr :id, :string, required: true
  attr :tooltip, :string, required: true
  attr :label, :string, default: nil

  defp forecast_pill(assigns) do
    ~H"""
    <div
      id={"status-#{@id}"}
      phx-hook="Tippy"
      data-tippy-delay="1000"
      data-tippy-content={@tooltip}
      class="flex w-(--status-width) flex-row gap-2 overflow-hidden"
    >
      <div class="flex h-6 w-full items-center justify-center rounded-md bg-grey-200 px-2 text-caps-sm font-medium whitespace-nowrap text-grey-700 uppercase">
        {@label || gettext("Forecast")}
      </div>
    </div>
    """
  end

  defp expected_invoice_label(expected, can_write?) do
    cond do
      can_write? and Recurrence.due?(expected) -> gettext("To be issued")
      expected.edited_at -> gettext("Changed")
      expected.recurring_invoice_id -> pgettext("invoice forecast", "Recurring")
      true -> gettext("Forecast")
    end
  end

  attr :party, :string, default: nil
  attr :description, :string, default: nil
  attr :bank_badge, :any, default: nil
  attr :invoice_source_badge_variant, :string, default: nil
  attr :expected_transaction, :atom, default: nil, values: [nil, :income, :expense]

  attr :expected_label, :string,
    default: nil,
    doc: "what is expected, when it is not a transaction"

  attr :phone_label, :string,
    default: nil,
    doc: "what the entry is, before its description on phones, where the status column is hidden"

  attr :paid_label, :string,
    default: nil,
    doc: "says in green on phones that the invoice was marked as paid; takes the place of `phone_label`"

  defp party_cell_content(assigns) do
    assigns = assign(assigns, :phone_label, assigns.paid_label || assigns.phone_label)

    ~H"""
    <div class="flex min-w-0 items-center gap-2.5">
      <.bank_badge :if={@bank_badge} institution={@bank_badge} size="mini" class="shrink-0" />
      <.invoice_source_badge
        :if={@invoice_source_badge_variant}
        variant={@invoice_source_badge_variant}
        size="small"
        class="shrink-0"
      />
      <.expected_transaction_badge
        :if={@expected_transaction}
        direction={Atom.to_string(@expected_transaction)}
        label={@expected_label}
        class="shrink-0"
      />
      <%!-- From xl one line, cut as a whole, which lets the column size to its full text, and
           the ellipsis takes the line's colour: the description's when there is one, as the
           line is cut within it, with the party kept black. Narrower, the description goes
           under the party instead of being cut to a few letters, each line cut on its own. --%>
      <span class={[
        "min-w-0 truncate",
        @description not in [nil, ""] && "text-grey-600"
      ]}>
        <span class="text-black max-xl:block max-xl:truncate">{@party}</span>
        <span
          :if={@description not in [nil, ""] or @phone_label}
          class={[
            "text-sm not-in-data-invoice-screen:role-secondary max-xl:block max-xl:truncate",
            @description in [nil, ""] && "text-grey-600 list-table:hidden"
          ]}
        >
          <span :if={@phone_label} class="list-table:hidden">
            <span class={[@paid_label && "font-medium text-moss-700"]}>{@phone_label}</span>{if(
              @description not in [nil, ""],
              do: " · "
            )}
          </span>{@description}
        </span>
      </span>
    </div>
    """
  end

  defp pluralize_transaction_count(count) do
    ngettext("%{count} transaction", "%{count} transactions", count)
  end

  # A group may hold transactions of several accounts; each of their banks is named.
  defp bank_badges_for_group(%TransactionGroup{transactions: transactions}) do
    transactions |> Enum.map(&BankBadges.badge_for_institution/1) |> Enum.uniq()
  end

  defp income_for_entry(%Transaction{} = transaction), do: transaction.direction == :income

  defp income_for_entry(%CostInvoice{effective_amount: %Money{} = amount}), do: Money.positive?(amount)

  defp income_for_entry(%CostInvoice{amount: amount}), do: Money.positive?(amount)

  defp income_for_entry(%SalesInvoice{effective_amount: %Money{} = amount}), do: Money.positive?(amount)

  # A draft without a currency has no amount yet; its row looks like any other sales draft.
  defp income_for_entry(%SalesInvoice{amount: nil}), do: true

  defp income_for_entry(%SalesInvoice{amount: amount}), do: Money.positive?(amount)

  defp income_for_entry(%{amount: amount}), do: Money.positive?(amount)
end
