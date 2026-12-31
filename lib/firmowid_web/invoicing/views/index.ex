# credo:disable-for-this-file ExDNA.Credo
# This LiveView currently combines orchestration for uploads, PubSub, and invoice grouping;
# removing duplication requires extracting domain-facing services across feature boundaries.
defmodule FirmowidWeb.Invoicing.Views.Index do
  @moduledoc false
  # TODO: move business logic (transaction grouping by party, get_active_months)
  # to domain actions/calculations — LiveView should only handle presentation
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Link
  import FirmowidWeb.Core.PubSubDebounce
  import FirmowidWeb.DesignSystem.Components.Badge
  import FirmowidWeb.DesignSystem.Components.Menu
  import FirmowidWeb.DesignSystem.Components.MonthPicker
  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [guard_upload_progress: 2]

  import FirmowidWeb.Management.Components.ListToolbar,
    only: [expanding_search: 1, search_empty_state: 1]

  import Phoenix.Component, except: [link: 1]

  alias Ash.Error.Invalid
  alias Ash.Notifier.Notification
  alias Firmowid.Analysis
  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Blobs.Blob
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Requisition
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.RecurringInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.Invoicing.TransactionGroup
  alias Firmowid.Ksef
  alias FirmowidWeb.Analysis.Utilities.CategoryColors
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Core.Toast
  alias FirmowidWeb.Inbox.Utilities.Navigation, as: InboxNavigation
  alias FirmowidWeb.Infrastructure.Components.UploadBadge
  alias FirmowidWeb.Infrastructure.UserAuth
  alias FirmowidWeb.Invoicing.Components.CostInvoiceUpload
  alias FirmowidWeb.Invoicing.Components.EntriesTable
  alias FirmowidWeb.Invoicing.FormHelpers
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias FirmowidWeb.Search.Utilities.SearchIndex
  alias FirmowidWeb.Transfers.Utilities.Navigation, as: TransfersNavigation
  alias Phoenix.LiveView.JS
  alias Phoenix.Socket.Broadcast

  require Ash.Query

  # Load definitions for invoice queries
  @cost_invoice_loads [
    :invoice_source,
    :transactions,
    :effective_amount,
    :effective_due_date,
    :effective_seller_display_name,
    correction_invoices: :invoice_source
  ]
  @sales_invoice_loads [
    :invoice_source,
    :amount,
    :effective_amount,
    :effective_due_date,
    :sales_invoice_items,
    :effective_buyer_display_name_label,
    :is_paid_on_issue,
    :is_paid_advance_correction,
    :is_settled_by_advances,
    corrections: [:invoice_source, :amount, :sales_invoice_items],
    collective_correction_shares: :correction,
    latest_correction: :sales_invoice_items,
    pro_forma: :buyer_display_name_label
  ]
  @sales_invoice_matching_loads [
    :reconciliation_status,
    :transactions,
    :effective_amount_due,
    :outstanding_amount
  ]

  # A busy company has hundreds of rows a month, and rendering them takes seconds, so the
  # list shows a screenful and a margin, and adds as many again as either end comes into view.
  @window_rows 40

  # Files of one upload change state in bursts, each change asking for the whole
  # page again; long enough to gather a burst, short enough to feel immediate.
  @gather_ms 500

  # Invoices still waiting for a payment, for the "unmatched" filters and their counts.
  @unmatched_cost %{date_field: :issue_date, reconciliation: :pending}
  @unmatched_sales %{date_field: :issue_date, reconciliation: :pending, submission: :confirmed}

  @impl true
  def mount(_params, _session, socket) do
    if can_view_invoicing?(socket.assigns.current_user) do
      mount_invoicing(socket)
    else
      {:ok,
       redirect(socket,
         to:
           UserAuth.signed_in_path_for_user(
             socket.assigns.current_user,
             socket.assigns.current_org.id
           )
       )}
    end
  end

  defp mount_invoicing(socket) do
    user = socket.assigns.current_user
    organization_id = user.member.organization_id

    scope = socket.assigns.ash_scope

    # The sales invoicing role issues invoices but neither uploads cost documents nor sees
    # costs, transactions, which invoices are matched or the bank connections; their reads
    # would be forbidden, and their broadcasts would carry what the role must not see.
    socket =
      assign(socket,
        can_issue?: Ash.can?({SalesInvoice, :draft}, scope),
        can_upload?: Ash.can?({CostInvoice, :create}, scope),
        costs_visible?: Ash.can?({CostInvoice, :list}, scope),
        matching_visible?: Ash.can?({SalesInvoiceTransaction, :read}, scope),
        connections_visible?: Ash.can?({Requisition, :read}, scope),
        bank_connected?: Ash.load!(socket.assigns.current_org, :bank_connected?, scope: scope).bank_connected?
      )

    if connected?(socket) do
      # Ash PubSub — invoicing resources
      if socket.assigns.costs_visible? do
        Endpoint.subscribe("blob:created:#{organization_id}")
        Endpoint.subscribe("blob:updated:#{organization_id}")
        Endpoint.subscribe("blob:destroyed:#{organization_id}")
        Endpoint.subscribe("cost_invoice:created:#{organization_id}")
        Endpoint.subscribe("cost_invoice:updated:#{organization_id}")
      end

      Endpoint.subscribe("sales_invoice:created:#{organization_id}")
      Endpoint.subscribe("sales_invoice:updated:#{organization_id}")
      Endpoint.subscribe("sales_invoice:destroyed:#{organization_id}")
      Endpoint.subscribe("pro_forma_invoice:created:#{organization_id}")
      Endpoint.subscribe("pro_forma_invoice:updated:#{organization_id}")
      Endpoint.subscribe("pro_forma_invoice:destroyed:#{organization_id}")
      Endpoint.subscribe("expected_invoice:created:#{organization_id}")
      Endpoint.subscribe("expected_invoice:updated:#{organization_id}")
      Endpoint.subscribe("expected_invoice:destroyed:#{organization_id}")
      Endpoint.subscribe("recurring_invoice:updated:#{organization_id}")
      if socket.assigns.matching_visible?, do: EntityTag.subscribe(organization_id)
      # Ash PubSub — finances
      Endpoint.subscribe("transaction:updated:#{organization_id}")
      Endpoint.subscribe("expected_transaction:updated:#{organization_id}")

      if socket.assigns.connections_visible? do
        Endpoint.subscribe("requisition:linked:#{organization_id}")
        Endpoint.subscribe("requisition:rejected:#{organization_id}")
        Endpoint.subscribe("requisition:expired:#{organization_id}")
      end

      # KSeF status (separate system)
      Ksef.subscribe_ksef_status(organization_id)
    end

    socket =
      if socket.assigns.can_upload? do
        allow_upload(
          socket,
          :file,
          [progress: guard_upload_progress(&handle_progress/3, :ash_scope)] ++
            CostInvoiceUpload.upload_options()
        )
      else
        socket
      end

    socket =
      socket
      |> assign(:page_title, "Fakturowanie")
      |> assign(:projects_column, nil)
      |> assign(:projects_loaded_at, nil)
      # A group's rows stay on the server, so a filter change or a reload of the list
      # leaves the group as the reader opened it.
      |> assign(:expanded_group_ids, MapSet.new())

    active_months =
      get_active_months(socket.assigns) ++
        [Date.beginning_of_month(Date.utc_today())]

    socket = assign(socket, :active_months, active_months)

    socket =
      socket
      |> assign(:transactions_debounce_timer, nil)
      |> assign(:unlinked_matches, %{})
      |> assign(:refetch_gathering?, false)

    {:ok, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <%!-- From md the bar holds issuing an invoice and a "more" menu with the other actions.
         The label shows as the bar has room for it, which depends on the sidebar, the month and
         the filters shown: the hook folds it to its short name, then to its icon, and then
         wraps the filters; on phones the actions float and keep their labels. Above the bar as
         much room as between it and the column headings below it, the same before and while
         scrolling: the bar starts at the top of the page, as it sticks there. --%>
    <div
      id="invoicing-toolbar"
      phx-hook=".FoldActions"
      phx-mounted={JS.ignore_attributes("data-fold-*")}
      class="group/toolbar sticky top-navbar z-10 flex justify-between bg-grey-100 py-4 data-fold-wrap:flex-wrap data-fold-wrap:gap-3! max-md:static max-md:z-auto max-md:flex-col max-md:gap-3 md:-mt-4 md:gap-4 md:pt-11 md:pb-3"
    >
      <script :type={Phoenix.LiveView.ColocatedHook} name=".FoldActions">
        // Each step folds the actions further, in this order, until the bar fits its width.
        // Folded fully and still too wide, the filters wrap under the rest, as on phones.
        const STEPS = ["data-fold-issue-short", "data-fold-issue", "data-fold-wrap"];

        export default {
          mounted() {
            this.desktop = window.matchMedia("(min-width: 48rem)");
            this.fit = () => this.fold();
            this.observer = new ResizeObserver(this.fit);
            this.observe();
            this.desktop.addEventListener("change", this.fit);
            this.fold();
          },
          updated() {
            this.observe();
            this.fold();
          },
          // Wrapped, the first group has no box of its own, so the search that widens and
          // narrows in it is watched too. Each list has its own search.
          observe() {
            const search = this.el.querySelector("[data-expanded]");
            [this.el, this.el.firstElementChild, search].forEach(el => el && this.observer.observe(el));
          },
          destroyed() {
            this.observer.disconnect();
            this.desktop.removeEventListener("change", this.fit);
          },
          fold() {
            STEPS.forEach(step => this.el.removeAttribute(step));
            if (!this.desktop.matches) return;
            for (const step of STEPS) {
              if (this.fits()) return;
              this.el.setAttribute(step, "");
            }
          },
          fits() {
            const [filters, actions] = this.el.children;
            const gap = parseFloat(getComputedStyle(this.el).columnGap) || 0;
            return filters.scrollWidth + gap + actions.scrollWidth <= this.el.clientWidth;
          }
        }
      </script>
      <div class="flex items-center gap-3 group-data-fold-wrap/toolbar:contents max-md:flex-wrap">
        <%!-- The label is the month scrolled to, set in the browser; the server renders the
             first one and leaves the input alone afterwards. --%>
        <.month_picker
          id="month"
          show_on_mobile
          active_months={@active_months}
          selected_date={@params.month}
          value={EntriesTable.month_label(@params.month)}
          widest_value={widest_month_label(@params.month)}
          phx-update="ignore"
          class="max-md:h-12 max-md:flex-1 md:[&>svg]:size-5!"
        />

        <%!-- The picker scrolls to the month, and the filters sit beside it. --%>
        <FirmowidWeb.Invoicing.Components.FilterBar.inbox_filters
          :if={@costs_visible?}
          params={@params}
          unmatched_count={unmatched_in_month(@unmatched_count, @visible_month)}
        />

        <%!-- On phones it stands beside the month, as tall; opened, it takes a row of its own.
             Invoices and transactions each have their own field. --%>
        <form class="contents" phx-submit="search">
          <.expanding_search
            id={"search-container-#{@params.filter}"}
            search={@params[:search] || ""}
            search_label={
              if @params.filter == :transactions,
                do: gettext("Search transactions"),
                else: gettext("Search invoices")
            }
            class="shrink-0 group-data-fold-wrap/toolbar:mr-auto max-md:w-12 max-md:data-[expanded=true]:order-1 max-md:[&_input]:h-12"
          />
        </form>

        <%!-- On phones the invoices to pay are reached from beside the search. --%>
        <.menu
          :if={transfers?(@costs_visible?, @params)}
          id="invoicing-phone-actions"
          label={gettext("More")}
          trigger_variant="tertiary"
          trigger_size="big"
          trigger_class="size-12 [&>svg]:size-5!"
          class="md:hidden"
        >
          <:trigger><.figma_icon name="three_dots_vertical" /></:trigger>
          <.transfer_batch_item id="invoice-transfers-link-phone" class="min-h-11" />
        </.menu>
      </div>

      <div
        phx-drop-target={@can_upload? && @uploads.file.ref}
        class="flex flex-row gap-3 max-md:contents"
      >
        <%!-- The bar's actions sit closer together than page actions elsewhere. --%>
        <.page_actions
          :if={@can_issue? or @can_upload?}
          label={gettext("Add invoice")}
          class="md:gap-3! md:*:gap-3!"
        >
          <:action :if={@can_upload?}>
            <%!-- On phones the control is a 56px pill: its curve passes 8px in from the corner. From
                 md the file is chosen from the "more" menu, while the input stays here. --%>
            <form
              id="upload-form"
              class="relative flex max-md:[--upload-badge-inset:0.5rem] md:hidden"
              phx-change="upload"
              phx-submit="upload"
            >
              <div class="hidden">
                <.live_file_input upload={@uploads.file} />
              </div>
              <FirmowidUI.Components.Button.button
                as="label"
                for={@uploads.file.ref}
                variant="tertiary"
                accent="rust"
                class="relative"
                data-fab
              >
                <span
                  :if={@currently_uploading_count == 0 and @processing_blobs_count == 0}
                  id="upload-hint"
                  phx-hook="Tippy"
                  data-tippy-content={
                    gettext(
                      "Invoices from foreign counterparties as PDF files or their photos (PNG, JPG)"
                    )
                  }
                  class="absolute top-0 left-0 size-full"
                />
                <Lucideicons.file />
                <span class="block sm:grow sm:text-center">
                  {gettext("Invoice from outside KSeF")}
                </span>
              </FirmowidUI.Components.Button.button>
              <UploadBadge.upload_badge
                id="upload-count-indicator"
                uploading={@currently_uploading_count}
                processing={@processing_blobs_count}
              />
            </form>
          </:action>
          <:action :if={@can_issue?}>
            <.link
              navigate={Navigation.sales_invoice_creator_path()}
              kind="button"
              variant="tertiary"
              accent="teal"
              id="sales-invoice-link"
              class="md:group-data-fold-issue/toolbar:px-1.75!"
              data-fab
            >
              <Lucideicons.square_pen class="size-6 md:size-5!" />
              <span class="md:group-data-fold-issue-short/toolbar:hidden">
                {gettext("Issue invoice")}
              </span>
              <span class="hidden md:group-data-fold-issue/toolbar:sr-only md:group-data-fold-issue-short/toolbar:block">
                {pgettext("toolbar short label", "Issue")}
              </span>
            </.link>
          </:action>
        </.page_actions>
        <.menu
          :if={transfers?(@costs_visible?, @params) or @invoicing_entries != [] or @can_upload?}
          id="invoicing-actions"
          label={gettext("More")}
          trigger_variant="tertiary"
          trigger_size="big"
          class="max-md:hidden"
        >
          <:trigger><.figma_icon name="three_dots_vertical" /></:trigger>
          <:trigger_badge :if={@can_upload?}>
            <UploadBadge.upload_badge
              id="invoicing-actions-upload-badge"
              uploading={@currently_uploading_count}
              processing={@processing_blobs_count}
            />
          </:trigger_badge>
          <.transfer_batch_item
            :if={transfers?(@costs_visible?, @params)}
            id="invoice-transfers-link"
          />
          <%!-- The download reads the month itself, so it is offered while the rows load and
               goes only when the list turns out empty. --%>
          <.menu_item
            :if={@invoicing_entries != []}
            id="download-button"
            phx-click={
              JS.push_focus(to: "#invoicing-actions-trigger") |> show_modal("download-modal")
            }
          >
            <.figma_icon name="download" />
            {gettext("Download invoices for %{month}",
              month: Firmowid.Cldr.Date.to_string!(@visible_month || @params.month, format: "LLLL")
            )}
          </.menu_item>
          <.menu_item
            :if={@can_upload?}
            id="upload-menu-item"
            phx-click={JS.dispatch("click", to: "##{@uploads.file.ref}")}
            phx-hook="Tippy"
            data-tippy-placement="left"
            data-tippy-trigger="mouseenter"
            data-tippy-content={
              gettext("Invoices from foreign counterparties as PDF files or their photos (PNG, JPG)")
            }
          >
            <.figma_icon name="file" />
            {gettext("Add invoice from outside KSeF")}
          </.menu_item>
        </.menu>
      </div>
    </div>
    <.live_component
      :if={@invoicing_entries != []}
      id="download-component"
      module={FirmowidWeb.Invoicing.Components.DownloadModal}
      month={@visible_month || @params.month}
      costs_visible={@costs_visible?}
    />
    <div class="relative mt-2 flex flex-col gap-4">
      <.search_empty_state
        :if={@params[:search] && @shown_entries == []}
        search={@params.search}
        search_id={"search-container-#{@params.filter}"}
      >
        <:icon>
          <Lucideicons.arrow_left_right :if={@params.filter == :transactions} class="text-grey-400" />
          <Lucideicons.file_text :if={@params.filter == :invoices} class="text-grey-400" />
        </:icon>
      </.search_empty_state>
      <EntriesTable.table
        :if={!(@params[:search] && @shown_entries == [])}
        mode={@params.filter}
        by_month
        opening_month={@params.month}
        name_first_month={@params.subfilter == :niedopasowane}
        invoicing_entries={@shown_entries && window_entries(@shown_entries, @entries_window)}
        more_loading={is_nil(@invoicing_entries) and @shown_entries != nil}
        load_newer={newer_entries?(@entries_window) && "load-newer-entries"}
        load_more={
          @shown_entries && older_entries?(@shown_entries, @entries_window) && "load-older-entries"
        }
        return_to={Navigation.invoicing_index_path(@params)}
        can_write_invoicing={can_write_invoicing?(@current_user)}
        matching_visible={@matching_visible?}
        bank_connected={@bank_connected?}
        scope={@ash_scope}
        projects={@projects_column}
        projects_loaded_at={@projects_loaded_at}
        expanded_group_ids={@expanded_group_ids}
      />

      <CostInvoiceUpload.drop_overlay :if={@can_upload?} upload={@uploads.file} class="-inset-3" />
    </div>
    """
  end

  # Invoices to pay are cost invoices, so the batch is offered where those are listed.
  defp transfers?(costs_visible?, params),
    do: costs_visible? and params.filter == :invoices and params.subfilter != :sprzedazowe

  attr :id, :string, required: true
  attr :class, :any, default: nil

  defp transfer_batch_item(assigns) do
    ~H"""
    <.menu_item id={@id} navigate={TransfersNavigation.batch_path(:cost_invoices)} class={@class}>
      <.figma_icon name="konta_bankowe" />
      {gettext("Transfer batch")}
      <.badge>BETA</.badge>
    </.menu_item>
    """
  end

  @impl true
  def handle_params(params, _url, socket) do
    parsed =
      params
      |> Navigation.parse_invoicing_index_params()
      |> visible_list(socket.assigns.costs_visible?)

    # Without a list asked for, the page leads to the inbox; only the lists of invoices
    # and transactions stay here.
    if is_nil(parsed.filter) do
      {:noreply, push_navigate(socket, to: InboxNavigation.inbox_path(:company), replace: true)}
    else
      if same_list?(socket.assigns[:params], parsed),
        do: {:noreply, narrow_list(socket, parsed)},
        else: {:noreply, load_list(socket, parsed)}
    end
  end

  # A new phrase narrows the entries already read, so they are not read again.
  defp same_list?(nil, _params), do: false

  defp same_list?(current, params),
    do: current[:search] != params[:search] and Map.delete(current, :search) == Map.delete(params, :search)

  defp narrow_list(socket, params) do
    socket
    |> assign(:params, params)
    |> assign(:entries_window, {0, @window_rows})
    |> assign_shown_entries()
  end

  defp load_list(socket, parsed) do
    # The other list counts other unmatched entries, so its count gives way until read.
    socket =
      if socket.assigns[:params][:filter] == parsed.filter,
        do: socket,
        else: assign(socket, :unmatched_count, nil)

    socket
    |> assign(:params, parsed)
    |> assign(:entries_window, {0, @window_rows})
    # Kept across patches, like the hook's own record of the month it last reported.
    |> assign_new(:visible_month, fn -> nil end)
    # Other params show other entries, so the old ones give way to placeholders.
    |> assign(:invoicing_entries, nil)
    |> assign(:newest_entries, nil)
    |> assign(:shown_entries, nil)
    |> read_newest_entries()
    |> refetch_invoicing_entries()
  end

  # A member who does not see costs sees only the sales invoices, whichever list was asked for;
  # the list still leads to the inbox when none was.
  defp visible_list(%{filter: nil} = params, false), do: params
  defp visible_list(params, false), do: %{params | filter: :invoices, subfilter: :sprzedazowe}
  defp visible_list(params, true), do: params

  # The picker is live before the entries arrive; until then there is nothing to scroll to.
  @impl true
  def handle_event("change-month", _params, %{assigns: %{invoicing_entries: nil}} = socket), do: {:noreply, socket}

  # The list already holds the chosen month, so the picker only scrolls to it, first
  # moving the window to its heading when the heading is not shown.
  def handle_event("change-month", %{"month" => month}, socket) do
    target = Date.from_iso8601!(month)
    # Months run newest first; a month without entries opens the next older one,
    # and a month older than every entry has nothing to show, so the hook only puts
    # the picker back on the month on screen.
    heading_index =
      Enum.find_index(socket.assigns.shown_entries, fn
        {:month, heading} -> Date.compare(heading, target) != :gt
        _entry -> false
      end)

    case heading_index do
      nil ->
        {:noreply, push_event(socket, "scroll-to-month", %{month: month})}

      index ->
        {first, count} = socket.assigns.entries_window

        window =
          if index in first..(first + count - 1)//1,
            do: {first, count},
            else: {index, @window_rows}

        {:noreply,
         socket
         |> assign(:entries_window, window)
         |> push_event("scroll-to-month", %{month: month})}
    end
  end

  # Typing replaces the history entry, so Back leaves the list instead of replaying phrases.
  def handle_event("search", %{"szukaj" => search}, socket) do
    params =
      case String.trim(search) do
        "" -> Map.delete(socket.assigns.params, :search)
        phrase -> Map.put(socket.assigns.params, :search, phrase)
      end

    # Enter or a trailing space repeats the phrase, which would read the whole list again.
    if params == socket.assigns.params,
      do: {:noreply, socket},
      else: {:noreply, push_patch(socket, to: Navigation.invoicing_index_path(params), replace: true)}
  end

  # The list downloads the month on screen, which the picker names.
  def handle_event("visible-month", %{"month" => month}, socket) do
    {:noreply, assign(socket, :visible_month, Date.from_iso8601!(month))}
  end

  def handle_event("load-older-entries", _params, socket) do
    {:noreply, update(socket, :entries_window, fn {first, count} -> {first, count + @window_rows} end)}
  end

  def handle_event("load-newer-entries", _params, socket) do
    {:noreply,
     update(socket, :entries_window, fn {first, count} ->
       newer = min(first, @window_rows)
       {first - newer, count + newer}
     end)}
  end

  @impl true
  def handle_event("upload", _, socket) do
    socket =
      socket
      |> CostInvoiceUpload.cancel_rejected()
      |> CostInvoiceUpload.assign_counts()

    {:noreply, socket}
  end

  def handle_event("toggle-skip-invoicing", %{"id" => id, "type" => type}, socket) do
    {:noreply, socket |> do_toggle_skip(id, type) |> recount_unmatched()}
  end

  # The user says the transaction paid another invoice; the toast takes back this very step.
  def handle_event("unlink-match", %{"id" => id}, socket) do
    scope = socket.assigns.ash_scope

    transaction =
      Finances.get_transaction!(id,
        load: [:cost_invoices_join_assoc, :sales_invoices_join_assoc],
        scope: scope
      )

    undo = JS.push("relink-match", value: %{id: id})

    case Invoicing.disconnect_transaction_from_all_invoices(transaction, scope) do
      {:ok, _transaction} ->
        LiveToast.send_toast(
          :success,
          gettext("Unlinked. The transaction waits for its invoice again."),
          action: fn assigns ->
            assigns = assign(assigns, :undo, undo)

            ~H"""
            <Toast.undo_action on_click={@undo} />
            """
          end
        )

        {:noreply,
         socket
         |> update(:unlinked_matches, &Map.put(&1, id, Invoicing.invoice_links(transaction)))
         |> refetch_invoicing_entries()}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not unlink the invoices."))}
    end
  end

  def handle_event("relink-match", %{"id" => id}, socket) do
    scope = socket.assigns.ash_scope
    invoices = Map.get(socket.assigns.unlinked_matches, id, [])

    case Invoicing.restore_invoice_links(id, invoices, scope) do
      # When something was linked meanwhile, the list shows that instead: the unlinking is no longer the last word.
      {:ok, _restored_or_linked_meanwhile} ->
        {:noreply, refetch_invoicing_entries(socket)}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not link this transaction to the invoice."))}
    end
  end

  # A group, or an invoice with its documents, opens and closes on the server: its rows exist only
  # while it is open, and the chevron follows the same state, so neither can drift from the other.
  def handle_event("toggle-group", %{"id" => id}, socket) do
    toggle = fn expanded ->
      if MapSet.member?(expanded, id),
        do: MapSet.delete(expanded, id),
        else: MapSet.put(expanded, id)
    end

    {:noreply, update(socket, :expanded_group_ids, toggle)}
  end

  # The group's button skips every one of its transactions, whether or not some were skipped already.
  def handle_event("toggle-skip-invoicing-group", %{"transaction_ids" => transaction_ids}, socket) do
    socket = Enum.reduce(transaction_ids, socket, &skip_transaction(&2, &1))
    {:noreply, recount_unmatched(socket)}
  end

  @impl true
  def handle_info(%Broadcast{payload: %Notification{resource: Transaction}}, socket) do
    {:noreply, debounce_refetch(socket, :invoicing_entries, 10_000)}
  end

  def handle_info(%Broadcast{payload: %Notification{resource: resource}}, socket)
      when resource in [ExpectedTransaction, ExpectedInvoice, RecurringInvoice] do
    active_months =
      get_active_months(socket.assigns) ++
        [Date.beginning_of_month(Date.utc_today())]

    {:noreply, socket |> assign(:active_months, active_months) |> refetch_invoicing_entries()}
  end

  # A project assigned in one row or by the assistant also shows on the transaction paying that invoice, and a
  # new project needs its colour. The rows read their projects themselves, so the list is
  # not read again.
  @impl true
  def handle_info(:entity_tags_changed, socket) do
    %{params: %{month: month}, ash_scope: scope} = socket.assigns

    {:noreply,
     socket
     |> assign(:projects_column, projects_column(month, scope))
     |> assign(:projects_loaded_at, System.monotonic_time())}
  end

  def handle_info({:debounced_refetch, :invoicing_entries}, socket) do
    {:noreply, refetch_invoicing_entries(socket)}
  end

  def handle_info(:gathered_refetch, socket) do
    {:noreply, socket |> assign(:refetch_gathering?, false) |> refetch_invoicing_entries()}
  end

  # Blob created — file is being processed, refresh list
  @impl true
  def handle_info(
        %Broadcast{
          payload: %Notification{resource: Blob, data: %{processing_target: :cost_invoice}, action: %{type: :create}}
        },
        socket
      ) do
    {:noreply, gather_refetch(socket)}
  end

  # Blob updated — processing state transitions
  @impl true
  def handle_info(
        %Broadcast{
          payload:
            %Notification{resource: Blob, action: %{type: :update}, data: %{processing_target: :cost_invoice}} =
              notification
        },
        socket
      ) do
    CostInvoiceUpload.toast_failure(notification)

    {:noreply, gather_refetch(socket)}
  end

  # Blob destroyed — invalid document uploaded
  @impl true
  def handle_info(
        %Broadcast{
          payload:
            %Notification{
              resource: Blob,
              data: %{processing_target: :cost_invoice},
              action: %{type: :destroy},
              metadata: %{reason: :invalid_document}
            } = notification
        },
        socket
      ) do
    CostInvoiceUpload.toast_failure(notification)

    {:noreply, socket}
  end

  # Blob destroyed — processing failed, or normal cleanup (delete invoice, etc.)
  @impl true
  def handle_info(
        %Broadcast{
          payload:
            %Notification{resource: Blob, data: %{processing_target: :cost_invoice}, action: %{type: :destroy}} =
              notification
        },
        socket
      ) do
    CostInvoiceUpload.toast_failure(notification)

    {:noreply, gather_refetch(socket)}
  end

  # Blobs of other targets (attachments, employment contracts) share the topics
  def handle_info(%Broadcast{payload: %Notification{resource: Blob}}, socket) do
    {:noreply, socket}
  end

  # Cost invoice created — show success toast with link
  @impl true
  def handle_info(
        %Broadcast{payload: %Notification{resource: CostInvoice, action: %{type: :create}} = notification},
        socket
      ) do
    socket = gather_refetch(socket)
    cost_invoice = notification.data
    cost_invoice_path = Navigation.cost_invoice_show_path(cost_invoice)

    LiveToast.send_toast(
      :success,
      "#{cost_invoice.issue_date} / #{cost_invoice.seller_display_name || cost_invoice.seller}",
      title: gettext("Invoice uploaded"),
      action: fn assigns ->
        assigns = assign(assigns, :cost_invoice_path, cost_invoice_path)

        ~H"""
        <FirmowidWeb.Core.Toast.view_action navigate={@cost_invoice_path} />
        """
      end
    )

    {:noreply, socket}
  end

  # Cost invoice connected to transaction — show match toast
  @impl true
  def handle_info(
        %Broadcast{payload: %Notification{resource: CostInvoice, action: %{name: :connect_transactions}, data: ci}},
        socket
      ) do
    socket = gather_refetch(socket)
    cost_invoice = ci

    LiveToast.send_toast(
      :success,
      "#{cost_invoice.issue_date} / #{cost_invoice.seller_display_name || cost_invoice.seller}",
      title: gettext("Invoice matched with a transaction"),
      action: fn assigns ->
        ~H"""
        <FirmowidWeb.Core.Toast.view_action navigate={Navigation.invoices_list_path()} />
        """
      end
    )

    {:noreply, socket}
  end

  # Cost invoice — debounced refetch to allow CSS animation to complete
  @impl true
  def handle_info(%Broadcast{payload: %Notification{resource: CostInvoice}}, socket) do
    {:noreply, debounce_refetch(socket, :invoicing_entries, 10_000)}
  end

  # Sales invoice — debounced refetch to allow CSS animation to complete
  @impl true
  def handle_info(%Broadcast{payload: %Notification{resource: SalesInvoice}}, socket) do
    {:noreply, debounce_refetch(socket, :invoicing_entries, 10_000)}
  end

  def handle_info(%Broadcast{payload: %Notification{resource: ProFormaInvoice}}, socket) do
    {:noreply, gather_refetch(socket)}
  end

  @impl true
  def handle_info({:ksef_invoice_status, _payload}, socket) do
    {:noreply, gather_refetch(socket)}
  end

  # Handle Ash native PubSub broadcasts for requisition status changes
  def handle_info(
        %Broadcast{topic: "requisition:" <> _, payload: %Notification{resource: Requisition, action: %{name: action}}},
        socket
      ) do
    {toast_type, message} =
      case action do
        :accept ->
          {:success, gettext("The bank account was connected successfully!")}

        :reject ->
          {:error, gettext("The bank connection was rejected. Please try again.")}

        _ ->
          {:info, gettext("The bank connection status has been updated.")}
      end

    LiveToast.send_toast(toast_type, message)

    {:noreply, socket}
  end

  defp handle_progress(:file, _, socket) do
    socket =
      case uploaded_entries(socket, :file) do
        {[_ | _] = entries, []} ->
          CostInvoiceUpload.consume(socket, entries)
          CostInvoiceUpload.assign_counts(socket)

        _ ->
          socket
      end

    {:noreply, socket}
  end

  defp do_toggle_skip(socket, id, "transaction") do
    tx = Finances.get_transaction!(id, scope: socket.assigns.ash_scope)
    set_transaction_skip(socket, tx, !tx.skip_invoicing)
  end

  defp do_toggle_skip(socket, id, "cost_invoice") do
    scope = socket.assigns.ash_scope
    cost_invoice = Invoicing.get_cost_invoice!(id, scope: scope)
    new_skip = !cost_invoice.skip_invoicing
    Invoicing.toggle_cost_invoice_skip!(cost_invoice, scope: scope)
    update_entry(socket, id, %{skip_invoicing: new_skip})
  end

  defp do_toggle_skip(socket, id, "sales_invoice") do
    scope = socket.assigns.ash_scope
    invoice = SalesInvoice.by_id!(id, scope: scope)

    opts = [scope: scope, load: [:reconciliation_status]]

    result =
      if invoice.skip_invoicing,
        do: Invoicing.restore_sales_invoice(invoice, opts),
        else: Invoicing.skip_sales_invoice(invoice, opts)

    case result do
      {:ok, updated_invoice} ->
        update_entry(
          socket,
          id,
          Map.take(updated_invoice, [:skip_invoicing, :reconciliation_status])
        )

      {:error, %Invalid{} = error} ->
        put_flash(socket, :error, FormHelpers.error_text(error))

      {:error, error} ->
        raise error
    end
  end

  defp skip_transaction(socket, id) do
    tx = Finances.get_transaction!(id, scope: socket.assigns.ash_scope)
    set_transaction_skip(socket, tx, true)
  end

  defp set_transaction_skip(socket, tx, skip?) do
    updated_transaction =
      Finances.set_transaction_skip_invoicing!(tx, %{skip_invoicing: skip?},
        load: [:reconciliation_status, :groupable?],
        scope: socket.assigns.ash_scope
      )

    update_entry(
      socket,
      tx.id,
      Map.take(updated_transaction, [:skip_invoicing, :reconciliation_status, :groupable?])
    )
  end

  # Until every entry arrives, the newest months show the change; the read in flight may have
  # missed it, so it starts again.
  defp update_entry(%{assigns: %{invoicing_entries: nil, newest_entries: [_ | _] = newest}} = socket, id, changes) do
    socket
    |> assign(:newest_entries, update_entries(newest, id, changes))
    |> assign_shown_entries()
    |> refetch_invoicing_entries()
  end

  # A click that arrives just after the params changed finds no rows; the new read shows the change.
  defp update_entry(%{assigns: %{invoicing_entries: nil}} = socket, _id, _changes), do: socket

  defp update_entry(socket, id, changes) do
    socket
    |> assign(:invoicing_entries, update_entries(socket.assigns.invoicing_entries, id, changes))
    |> assign_shown_entries()
  end

  # A grouped transaction may split its group or empty it, and an unskipped one may join a
  # group. Then the list is read back as its transactions and grouped again, so the counts,
  # sums and rows are current without waiting for the next read. Any other change, like an
  # invoice or a single skipped transaction, keeps its row where it is.
  defp update_entries(entries, id, changes) do
    update = fn
      %{id: ^id} = entry -> Map.merge(entry, changes)
      other -> other
    end

    entries =
      Enum.map(entries, fn
        %TransactionGroup{} = group ->
          %{group | transactions: Enum.map(group.transactions, update)}

        entry ->
          update.(entry)
      end)

    if regroup_entries?(entries, id, changes) do
      entries |> ungrouped() |> with_month_separators()
    else
      entries
    end
  end

  defp regroup_entries?(entries, id, changes) do
    changes[:groupable?] == true or
      Enum.any?(entries, fn
        %TransactionGroup{transactions: transactions} -> Enum.any?(transactions, &(&1.id == id))
        _entry -> false
      end)
  end

  # Analysis members assign entries to the projects active in the month.
  defp projects_column(month, scope) do
    if scope.actor.member.role in [:admin, :accountant] do
      %{
        projects: Analysis.list_available_categories(month, scope),
        colors: CategoryColors.for_definitions(TagDefinition.list_tag_definitions!(scope: scope)),
        scope: scope,
        can_write: true
      }
    end
  end

  # Reloads once, shortly after the first change of a burst.
  defp gather_refetch(%{assigns: %{refetch_gathering?: true}} = socket), do: socket

  defp gather_refetch(socket) do
    Process.send_after(self(), :gathered_refetch, @gather_ms)
    assign(socket, :refetch_gathering?, true)
  end

  # The entries are read in a task, so the page shows at once and its rows follow. A task
  # starts only once connected, so the static render leaves them to the connected one
  # instead of reading them twice. A later read replaces the result of an earlier one.
  # The lists show every month, newest first.
  defp refetch_invoicing_entries(socket) do
    %{params: %{filter: filter, subfilter: subfilter}, matching_visible?: matching_visible?} =
      socket.assigns

    scope = socket.assigns.ash_scope

    socket
    |> CostInvoiceUpload.assign_counts()
    |> start_unmatched_count(filter, scope)
    |> start_async(:invoicing_entries, fn ->
      nil
      |> fetch_entries(nil, filter, subfilter, matching_visible?, scope)
      |> with_month_separators()
    end)
  end

  # A click changes its row at once, while the list is read again only seconds later: the count
  # beside the filter must not wait for that read.
  defp recount_unmatched(%{assigns: %{params: %{filter: filter}, ash_scope: scope}} = socket),
    do: start_unmatched_count(socket, filter, scope)

  # The "unmatched" filter of a list counts its entries still waiting to be matched, month by
  # month: invoices without a payment or transactions without a document. It shows only while
  # there is something on the other side to match them with.
  defp start_unmatched_count(%{assigns: %{costs_visible?: false}} = socket, _filter, _scope),
    do: assign(socket, :unmatched_count, %{})

  defp start_unmatched_count(socket, filter, scope) do
    start_async(socket, :unmatched_count, fn ->
      if unmatched_by_month(other_side(filter), scope) == %{},
        do: %{},
        else: unmatched_by_month(filter, scope)
    end)
  end

  defp other_side(:invoices), do: :transactions
  defp other_side(:transactions), do: :invoices

  defp unmatched_by_month(:transactions, scope) do
    %{reconciliation: :pending}
    |> Finances.query_to_list_transactions(scope: scope)
    |> Ash.Query.select([:booking_date])
    |> Ash.read!(scope: scope)
    |> Enum.map(& &1.booking_date)
    |> count_by_month()
  end

  defp unmatched_by_month(:invoices, scope) do
    [
      Invoicing.query_to_list_cost_invoices(Map.put(@unmatched_cost, :merge_corrections, true),
        scope: scope
      ),
      Invoicing.query_to_list_sales_invoices(@unmatched_sales, scope: scope)
    ]
    |> Enum.flat_map(fn query ->
      query
      |> Ash.Query.filter(not is_nil(issue_date))
      |> Ash.Query.select([:issue_date])
      |> Ash.read!(scope: scope)
      |> Enum.map(& &1.issue_date)
    end)
    |> count_by_month()
  end

  defp count_by_month(dates), do: dates |> Enum.reject(&is_nil/1) |> Enum.frequencies_by(&Date.beginning_of_month/1)

  # The month on screen counts its own unmatched entries; until the list reports which month
  # that is, every month counts.
  defp unmatched_in_month(nil, _month), do: nil
  defp unmatched_in_month(by_month, nil), do: by_month |> Map.values() |> Enum.sum()

  defp unmatched_in_month(by_month, month), do: Map.get(by_month, Date.beginning_of_month(month), 0)

  @impl true
  def handle_async(:invoicing_entries, {:ok, entries}, socket) do
    %{params: %{month: month}, ash_scope: scope} = socket.assigns

    {:noreply,
     socket
     |> assign(:invoicing_entries, entries)
     |> assign(:newest_entries, nil)
     |> assign_shown_entries()
     |> assign_projects_column(month, scope)}
  end

  def handle_async(:invoicing_entries, {:exit, reason}, _socket), do: exit(reason)

  def handle_async(:unmatched_count, {:ok, count}, socket), do: {:noreply, assign(socket, :unmatched_count, count)}

  def handle_async(:unmatched_count, {:exit, reason}, _socket), do: exit(reason)

  # The newest months show until every entry arrives, unless the params changed meanwhile or
  # every entry is already there. Without newest entries, the placeholders stay rather than
  # telling that the list is empty.
  def handle_async(:newest_entries, {:ok, {params, entries}}, socket) do
    %{params: current_params, invoicing_entries: all_entries, ash_scope: scope} = socket.assigns

    # A phrase typed meanwhile narrows these entries too.
    if Map.delete(params, :search) == Map.delete(current_params, :search) and is_nil(all_entries) and
         entries != [] do
      {:noreply,
       socket
       |> assign(:newest_entries, entries)
       |> assign_shown_entries()
       |> assign_projects_column(params.month, scope)}
    else
      {:noreply, socket}
    end
  end

  def handle_async(:newest_entries, {:exit, reason}, _socket), do: exit(reason)

  # Projects change without the entries changing (another session, the assistant, tracked
  # time), so every reload makes the rows on screen read theirs again.
  defp assign_projects_column(socket, month, scope) do
    socket
    |> assign(:projects_column, projects_column(month, scope))
    |> assign(:projects_loaded_at, System.monotonic_time())
  end

  # The list reads all of a company's entries, which takes a while for a busy one, so the
  # current and previous months are read alongside to show first. A company whose entries
  # all fall within them has nothing to show sooner.
  defp read_newest_entries(socket) do
    %{
      params: params,
      active_months: active_months,
      matching_visible?: matching_visible?,
      ash_scope: scope
    } =
      socket.assigns

    from = Date.utc_today() |> Date.beginning_of_month() |> Date.shift(month: -1)

    if Date.before?(Enum.min(active_months, Date), from) do
      start_async(socket, :newest_entries, fn ->
        entries =
          from
          |> fetch_entries(nil, params.filter, params.subfilter, matching_visible?, scope)
          |> with_month_separators()

        {params, entries}
      end)
    else
      socket
    end
  end

  # `count` entries from the `first` one. Starting within a month, they come under its
  # heading, which names the month on top; a list without headings has none to add.
  defp window_entries(entries, {first, count}) do
    case Enum.slice(entries, first, count) do
      [{:month, _month} | _rest] = window ->
        window

      window ->
        heading =
          entries
          |> Enum.take(first)
          |> Enum.reverse()
          |> Enum.find(&match?({:month, _month}, &1))

        if heading, do: [heading | window], else: window
    end
  end

  defp newer_entries?({first, _count}), do: first > 0

  # Every entry once read; until then the newest months, when they came first. A phrase not
  # found among the newest may still be further back, so the placeholders stay.
  defp assign_shown_entries(%{assigns: %{invoicing_entries: entries, newest_entries: newest, params: params}} = socket) do
    shown =
      case {entries, newest && narrow_entries(newest, params[:search])} do
        {nil, []} -> nil
        {nil, found} -> found
        {entries, _newest} -> narrow_entries(entries, params[:search])
      end

    assign(socket, :shown_entries, shown)
  end

  defp narrow_entries(entries, nil), do: entries

  # Grouped again from the transactions found, so a group counts and sums only those.
  defp narrow_entries(entries, phrase),
    do: entries |> ungrouped() |> SearchIndex.narrow(phrase) |> with_month_separators()

  defp ungrouped(entries) do
    Enum.flat_map(entries, fn
      %TransactionGroup{transactions: transactions} -> transactions
      {:month, _month} -> []
      entry -> [entry]
    end)
  end

  defp older_entries?(entries, {first, count}), do: length(entries) > first + count

  # The picker names the month on screen; sized for the longest name, it keeps its width,
  # and the filters their place, while scrolling.
  defp widest_month_label(month) do
    1..12
    |> Enum.map(&EntriesTable.month_label(%{month | month: &1, day: 1}))
    |> Enum.max_by(&String.length/1)
  end

  # Entries are grouped within their month, so a group never spans two separators.
  defp with_month_separators(entries) do
    entries
    |> Enum.group_by(&(&1 |> entry_date() |> Date.beginning_of_month()))
    |> Enum.sort_by(fn {month, _entries} -> month end, {:desc, Date})
    |> Enum.flat_map(fn {month, month_entries} ->
      [{:month, month} | group_cost_transactions_by_party(month_entries)]
    end)
  end

  defp group_cost_transactions_by_party(entries) do
    {transactions, other_entries} = Enum.split_with(entries, &match?(%Transaction{}, &1))
    # A matched or skipped transaction stays a row of its own, where its undo button is.
    {groupable, standalone} = Enum.split_with(transactions, & &1.groupable?)

    # Group by the counterparty, direction and currency, ignoring the spelling: the bank may
    # write the same party with another case or spacing. The display fallback is
    # intentionally not used here, as unrelated transactions must not share a group.
    {groups, leftover} =
      groupable
      |> Enum.group_by(&{kind_for_transaction(&1), party_key(&1), currency_of(&1)})
      |> Enum.split_with(fn {_group_key, txns} -> length(txns) >= 2 end)

    group_structs =
      Enum.map(groups, fn {{kind, _party_key, currency}, txns} ->
        build_transaction_group(kind, currency, txns)
      end)

    order_entries_for_display(group_structs ++ Enum.flat_map(leftover, &elem(&1, 1)) ++ standalone ++ other_entries)
  end

  defp currency_of(%Transaction{amount: amount}), do: amount |> Money.to_currency_code() |> Atom.to_string()

  defp kind_for_transaction(%Transaction{direction: :expense}), do: :cost
  defp kind_for_transaction(%Transaction{}), do: :income

  defp party_key(%Transaction{counterparty_name: name}) do
    name |> String.trim() |> String.downcase() |> String.replace(~r/\s+/u, " ")
  end

  defp build_transaction_group(kind, currency, transactions) do
    total =
      Enum.reduce(transactions, Decimal.new(0), fn transaction, acc ->
        signed_amount = transaction.signed_amount
        Decimal.add(acc, Money.to_decimal(signed_amount))
      end)

    # Newest first, same-day rows by id as the read orders them, so the first transaction
    # really is the newest and names the group.
    transactions =
      Enum.sort(transactions, fn a, b ->
        case Date.compare(a.booking_date, b.booking_date) do
          :gt -> true
          :lt -> false
          :eq -> a.id <= b.id
        end
      end)

    first_transaction = List.first(transactions)

    id =
      transaction_group_id(
        kind,
        party_key(first_transaction),
        Date.beginning_of_month(first_transaction.booking_date),
        currency
      )

    %TransactionGroup{
      id: id,
      # The bank may spell the party differently in each transaction; the newest one names the group.
      party: String.trim(first_transaction.counterparty_name),
      total: total,
      count: length(transactions),
      currency: currency,
      date: first_transaction.booking_date,
      value_date: transactions |> Enum.map(& &1.value_date) |> Enum.max(Date),
      transactions: transactions
    }
  end

  # A party's transactions are grouped within each month and currency, and the list shows
  # the same party's group in many months, each needing its own id.
  defp transaction_group_id(kind, party, month, currency) do
    # A digest, as the party is unbounded text: short enough for a DOM id, stable for the
    # same group, and long enough that two groups never share it.
    digest =
      :sha256
      |> :crypto.hash(:erlang.term_to_binary({kind, party, month, currency}))
      |> Base.url_encode64(padding: false)
      |> binary_part(0, 22)

    "group-#{kind}-#{digest}"
  end

  # Unordered: the list orders its entries once they are grouped by party.
  defp fetch_entries(from, to, filter, subfilter, matching_visible?, scope) do
    filter
    |> entry_reads(subfilter)
    |> Enum.flat_map(fn
      {:cost_invoices, args} ->
        list_cost_invoices(from, to, args, scope)

      {:sales_invoices, args} ->
        list_sales_invoices(from, to, args, matching_visible?, scope)

      :pro_formas ->
        list_pro_formas(from, to, scope)

      :expected_invoices ->
        Invoicing.list_expected_invoices!(%{date_from: from, date_to: to, open: true},
          load: [:buyer_display_name_label],
          scope: scope
        )

      {:transactions, args} ->
        list_transactions(from, to, args, scope)

      {:transactions, args, direction} ->
        from |> list_transactions(to, args, scope) |> Enum.filter(&(&1.direction == direction))

      :expected_transactions ->
        list_expected_transactions(from, to, scope)
    end)
  end

  @issued %{date_field: :issue_date}

  # The side filters of the lists: sales or purchase invoices, incoming or outgoing transactions.
  # A pro forma and an expected invoice stand among the sales invoices, though they are none.
  defp entry_reads(:invoices, :sprzedazowe), do: [{:sales_invoices, @issued}, :pro_formas, :expected_invoices]

  defp entry_reads(:invoices, :zakupowe), do: [{:cost_invoices, @issued}]

  # Invoices of both sides still waiting for a payment; matching one takes it off the list.
  defp entry_reads(:invoices, :niedopasowane),
    do: [{:cost_invoices, @unmatched_cost}, {:sales_invoices, @unmatched_sales}]

  defp entry_reads(:transactions, :wplywy), do: [{:transactions, %{}, :income}]
  defp entry_reads(:transactions, :wydatki), do: [{:transactions, %{}, :expense}]

  defp entry_reads(:transactions, :niedopasowane), do: [{:transactions, %{reconciliation: :pending}}]

  defp entry_reads(:invoices, _subfilter),
    do: [{:cost_invoices, @issued}, {:sales_invoices, @issued}, :pro_formas, :expected_invoices]

  defp entry_reads(:transactions, _subfilter), do: [{:transactions, %{}}, :expected_transactions]

  defp list_cost_invoices(from, to, extra_args, scope) do
    args = Map.merge(%{date_from: from, date_to: to, merge_corrections: true}, extra_args)

    Invoicing.list_cost_invoices!(args,
      load: @cost_invoice_loads,
      scope: scope,
      query: dated_only(from)
    )
  end

  defp list_sales_invoices(from, to, extra_args, matching_visible?, scope) do
    args = Map.merge(%{date_from: from, date_to: to}, extra_args)

    Invoicing.list_sales_invoices!(args,
      load: @sales_invoice_loads ++ if(matching_visible?, do: @sales_invoice_matching_loads, else: []),
      scope: scope,
      query: dated_only(from)
    )
  end

  # Once an invoice is made from a pro forma, the invoice's row carries it.
  @without_invoice [sales_invoice_id: [is_nil: true]]

  defp list_pro_formas(from, to, scope) do
    Invoicing.list_pro_formas!(%{date_from: from, date_to: to},
      load: [:buyer_display_name_label],
      query: [filter: @without_invoice],
      scope: scope
    )
  end

  # The whole list asks for no date range, which would include invoices without an issue
  # date; they belong to no month, as a month's range never held them either.
  defp dated_only(nil), do: [filter: [issue_date: [is_nil: false]]]
  defp dated_only(_from), do: []

  defp list_transactions(from, to, extra_args, scope) do
    args = Map.merge(%{date_from: from, date_to: to}, extra_args)

    Finances.list_transactions!(args,
      load: [
        :amount,
        :cost_invoices,
        :sales_invoices,
        :bank_account,
        :direction,
        :signed_amount,
        :counterparty_name,
        :counterparty_display_name,
        :groupable?,
        :reconciliation_status
      ],
      # Grouped transactions keep this order, so same-day ones need the tie broken.
      query: [sort: [booking_date: :desc, id: :asc]],
      scope: scope
    )
  end

  defp list_expected_transactions(from, to, scope) do
    Finances.list_expected_transactions!(%{date_from: from, date_to: to, fulfilled: false},
      scope: scope
    )
  end

  # Only the entries the member sees; the others' reads would be forbidden.
  defp get_active_months(%{ash_scope: scope} = assigns) do
    sales_dates = Invoicing.list_sales_invoices!(query: [select: [:issue_date]], scope: scope)

    pro_forma_dates =
      Invoicing.list_pro_formas!(
        query: [select: [:issue_date], filter: @without_invoice],
        scope: scope
      )

    expected_invoice_dates =
      Invoicing.list_expected_invoices!(%{open: true},
        query: [select: [:issue_date]],
        scope: scope
      )

    cost_dates =
      if assigns.costs_visible?,
        do: Invoicing.list_cost_invoices!(query: [select: [:issue_date]], scope: scope),
        else: []

    {transaction_dates, expected_dates} =
      if assigns.matching_visible? do
        {Finances.list_transactions!(query: [select: [:booking_date]], scope: scope),
         Finances.list_expected_transactions!(%{fulfilled: false},
           query: [select: [:date]],
           scope: scope
         )}
      else
        {[], []}
      end

    (Enum.map(
       sales_dates ++ pro_forma_dates ++ expected_invoice_dates ++ cost_dates,
       & &1.issue_date
     ) ++
       Enum.map(transaction_dates, & &1.booking_date) ++ Enum.map(expected_dates, & &1.date))
    |> Enum.map(&Date.beginning_of_month/1)
    |> Enum.uniq()
    |> Enum.sort(Date)
  end

  defp order_entries_for_display(entries) do
    Enum.sort(entries, fn a, b ->
      cond do
        # Draft invoices, pro formas and forecasts first.
        entry_draft?(a) != entry_draft?(b) ->
          entry_draft?(a)

        entry_matched?(a) != entry_matched?(b) ->
          # Unmatched first
          not entry_matched?(a)

        entry_date(a) != entry_date(b) ->
          # Newer first
          Date.after?(entry_date(a), entry_date(b))

        # Invoice number descending (only SalesInvoice)
        (inv_a = entry_invoice_number(a)) != (inv_b = entry_invoice_number(b)) ->
          inv_a >= inv_b

        true ->
          a.id < b.id
      end
    end)
  end

  defp entry_date(%SalesInvoice{issue_date: date}), do: date
  defp entry_date(%CostInvoice{issue_date: date}), do: date
  defp entry_date(%ProFormaInvoice{issue_date: date}), do: date
  defp entry_date(%ExpectedInvoice{issue_date: date}), do: date
  defp entry_date(%Transaction{booking_date: date}), do: date
  defp entry_date(%ExpectedTransaction{date: date}), do: date
  defp entry_date(%TransactionGroup{date: date}), do: date

  # A sales invoice may be paid by an expected transaction, which its status already counts.
  defp entry_matched?(%SalesInvoice{} = invoice), do: invoice.reconciliation_status in [:matched, :skipped]

  # Listed only until an invoice is made from it.
  defp entry_matched?(%struct{}) when struct in [ProFormaInvoice, ExpectedInvoice], do: false

  defp entry_matched?(%CostInvoice{} = invoice), do: invoice.transactions != [] or invoice.skip_invoicing

  defp entry_matched?(%Transaction{} = tx), do: tx.reconciliation_status in [:matched, :skipped]

  # Groups only contain unmatched transactions by design
  defp entry_matched?(%TransactionGroup{}), do: false

  # Only unfulfilled expectations are listed.
  defp entry_matched?(%ExpectedTransaction{}), do: false

  # Expectations remain drafts until their linked transaction replaces them in the list.
  defp entry_draft?(%SalesInvoice{invoice_number: num}), do: is_nil(num)
  defp entry_draft?(%ProFormaInvoice{}), do: true
  defp entry_draft?(%ExpectedInvoice{}), do: true
  defp entry_draft?(%ExpectedTransaction{}), do: true
  defp entry_draft?(_), do: false

  defp entry_invoice_number(%SalesInvoice{invoice_number: num}), do: num
  defp entry_invoice_number(_), do: nil

  defp can_write_invoicing?(user) do
    Ash.can_do_all?([{SalesInvoice, :draft}, {CostInvoice, :create}], user)
  end

  defp can_view_invoicing?(user) do
    Ash.can?({SalesInvoice, :list}, user)
  end
end
