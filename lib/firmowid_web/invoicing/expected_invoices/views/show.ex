defmodule FirmowidWeb.Invoicing.ExpectedInvoices.Views.Show do
  @moduledoc "The page of an expected invoice: how it will look, and issuing, skipping or deleting it."
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Alert
  import FirmowidWeb.DesignSystem.Components.Badge
  import FirmowidWeb.DesignSystem.Components.Menu
  import FirmowidWeb.Invoicing.FormHelpers, only: [error_text: 1, messages_text: 1]
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.ExpectedInvoice.Document
  alias Firmowid.Invoicing.ExpectedInvoice.IssueFailure
  alias Firmowid.Invoicing.RecurringInvoice.Occurrences
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.LocalDate
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Invoicing.Components.InvoiceDetails
  alias FirmowidWeb.Invoicing.Components.InvoicePage
  alias FirmowidWeb.Invoicing.Components.Recurrence
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias Phoenix.Socket.Broadcast

  @loads [:buyer_display_name_label, :recurring_invoice, sales_invoice: [:amount_due]]

  @impl true
  def mount(%{"id" => id} = params, _session, socket) do
    scope = socket.assigns.ash_scope

    case Invoicing.get_expected_invoice(id, scope: scope, load: @loads) do
      {:ok, expected} ->
        # Deleting a draft reopens the forecast it was made from without updating it.
        if connected?(socket) do
          for topic <-
                ~w(expected_invoice:updated expected_invoice:destroyed recurring_invoice:updated sales_invoice:updated sales_invoice:destroyed),
              do: Endpoint.subscribe("#{topic}:#{scope.tenant}")
        end

        {:ok,
         socket
         |> assign(:page_title, gettext("Invoice forecast"))
         |> assign(:no_padding, true)
         |> assign(:return_to, Navigation.return_to_path(params["powrot_do"]))
         |> assign(:can_write?, Ash.can?({expected, :link_invoice}, scope))
         |> assign(:logo_url, Invoicing.get_logo_url(scope.tenant, scope: scope))
         |> assign_expected(expected)}

      {:error, _not_found} ->
        raise Ecto.NoResultsError, queryable: ExpectedInvoice
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="expected-invoice-show" class="flex flex-col">
      <InvoicePage.band
        accent="teal"
        pale
        number={gettext("Invoice forecast")}
        title={@expected.buyer_display_name_label}
        return_to={@return_to}
      >
        <:actions>
          <.link
            :if={@can_write? and @expected.is_open}
            id="edit-expected-invoice"
            kind="button"
            variant="outline"
            navigate={Navigation.expected_invoice_edit_path(@expected)}
          >
            {pgettext("invoice forecast", "Edit")}
          </.link>
          <.menu
            :if={@can_write? and (@expected.is_open or is_nil(@expected.recurring_invoice_id))}
            id="expected-invoice-actions"
            label={gettext("More actions")}
            panel_class="w-70"
            trigger_class="size-9 text-grey-900 [&>svg]:size-5"
          >
            <.menu_item
              :if={@expected.is_open}
              id="skip-expected-invoice"
              description={
                gettext(
                  "For an invoice you will not issue. It leaves the list, and you can restore it here."
                )
              }
              phx-click="skip"
            >
              {gettext("Skip")}
            </.menu_item>
            <%!-- The cycle would add a deleted occurrence again, so one is only skipped. --%>
            <.menu_item
              :if={is_nil(@expected.recurring_invoice_id)}
              id="delete-expected-invoice"
              tone="danger"
              description={
                gettext("The forecast disappears for good. An invoice created from it stays.")
              }
              phx-click="delete"
              data-confirm={gettext("Delete this invoice forecast?")}
            >
              {gettext("Delete")}
            </.menu_item>
          </.menu>
        </:actions>
        <:summary>
          <InvoicePage.summary_item label={pgettext("sales invoice settlement", "Amount due")} first>
            <InvoicePage.summary_amount accent="teal" amount={@expected.amount} />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item label={gettext("Planned issue date")}>
            <InvoicePage.summary_value
              value={@expected.issue_date}
              note={
                if(@expected.is_open,
                  do: InvoicePage.days_note(@expected.issue_date, LocalDate.today())
                )
              }
            />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item label={gettext("Payment term")}>
            <InvoicePage.summary_value value={
              ngettext("%{count} day", "%{count} days", @expected.payment_days)
            } />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item label={gettext("Status")}>
            <div>
              <.badge tone={if(issued?(@expected), do: "success", else: "neutral")}>
                {status(@expected)}
              </.badge>
            </div>
          </InvoicePage.summary_item>
        </:summary>
      </InvoicePage.band>

      <InvoicePage.columns>
        <:left>
          <%!-- The document is the panel: its own sheet needs no title and no frame around it. --%>
          <section
            id="expected-invoice-document"
            aria-label={gettext("Invoice forecast")}
            class="overflow-hidden rounded-sm bg-white"
          >
            <InvoiceDetails.scalable_invoice_preview
              id={"preview-#{@expected.id}"}
              class="max-w-full min-w-0"
            >
              <FirmowidUI.Invoicing.Components.SalesInvoice.sales_invoice
                sales_invoice={@document}
                logo_url={@logo_url}
                show_vat={@current_org.is_vat_payer}
                firmowid_branding={Invoicing.firmowid_branding?(@current_org)}
              />
            </InvoiceDetails.scalable_invoice_preview>
          </section>
        </:left>
        <:right>
          <InvoicePage.panel
            :if={@can_write? or @expected.sales_invoice}
            id="expected-invoice-invoice"
            title={gettext("Invoice")}
          >
            <%= cond do %>
              <% @expected.sales_invoice -> %>
                <.linked_invoice invoice={@expected.sales_invoice} />
              <% @expected.skipped_at -> %>
                <InvoicePage.panel_text>
                  {gettext("You skipped this forecast, so it is not on the invoice list.")}
                </InvoicePage.panel_text>
                <.button
                  id="unskip-expected-invoice"
                  type="button"
                  variant="outline"
                  class="self-start"
                  phx-click="unskip"
                >
                  {gettext("Restore")}
                </.button>
              <% not @expected.is_open -> %>
                <InvoicePage.panel_text>
                  {gettext(
                    "The cycle is paused, so this forecast is not on the invoice list. Resume the cycle to issue it."
                  )}
                </InvoicePage.panel_text>
              <% true -> %>
                <.alert :if={@expected.issue_failure} id="expected-invoice-failure" tone="danger">
                  {gettext("Firmowid could not issue this invoice automatically: %{reason}",
                    reason: messages_text(IssueFailure.load(@expected.issue_failure))
                  )}
                </.alert>
                <InvoicePage.panel_text>
                  {if(issued_by_itself?(@expected),
                    do:
                      gettext(
                        "Firmowid will issue this invoice on %{date} and send it to KSeF. Until then you can change or skip it.",
                        date: Recurrence.full_date(@expected.issue_date)
                      ),
                    else:
                      gettext(
                        "This is a forecast: it has no number, is not in KSeF and does not count as a sale. You check the invoice before it is issued."
                      )
                  )}
                </InvoicePage.panel_text>
                <.button
                  id="issue-expected-invoice"
                  type="button"
                  variant="primary"
                  accent="teal"
                  class="self-start"
                  phx-click="issue"
                  phx-disable-with={gettext("Processing...")}
                >
                  {gettext("Issue invoice")}
                </.button>
            <% end %>
          </InvoicePage.panel>

          <InvoicePage.panel
            :if={@expected.edited_at && @can_write? && Occurrences.open?(@expected)}
            id="expected-invoice-edited"
            title={gettext("Changed manually")}
          >
            <:action>
              <.button
                id="follow-cycle"
                type="button"
                variant="outline"
                size="small"
                phx-click="follow_cycle"
              >
                {gettext("Restore from the cycle")}
              </.button>
            </:action>
            <dl :if={@differences != []} class="flex flex-col gap-2 text-sm">
              <div
                :for={{label, before, now} <- @differences}
                class="grid gap-x-4 sm:grid-cols-[8rem_minmax(0,1fr)]"
              >
                <dt class="text-grey-600">{label}</dt>
                <dd class="flex flex-wrap items-center gap-x-2 text-grey-900">
                  <s class="text-grey-600">{before}</s>
                  <Lucideicons.arrow_right class="size-3.5 text-grey-400" aria-hidden="true" />
                  <span class="font-medium">{now}</span>
                </dd>
              </div>
            </dl>
            <InvoicePage.panel_text>
              {gettext("Changes of the cycle settings do not touch this invoice.")}
            </InvoicePage.panel_text>
          </InvoicePage.panel>

          <InvoicePage.panel
            :if={@expected.recurring_invoice}
            id="expected-invoice-cycle"
            title={gettext("Cycle")}
          >
            <:action>
              <.link
                id="cycle-settings"
                kind="button"
                variant="outline"
                size="small"
                navigate={Navigation.recurring_invoice_path(@expected.recurring_invoice_id)}
              >
                {gettext("Cycle settings")}
              </.link>
            </:action>
            <InvoicePage.panel_text>
              {if(@expected.recurring_invoice.paused_on,
                do: gettext("Paused"),
                else: Recurrence.summary(@expected.recurring_invoice)
              )}
            </InvoicePage.panel_text>
            <Recurrence.occurrence_list
              id="cycle-occurrences"
              occurrences={@occurrences}
              current_id={@expected.id}
            />
          </InvoicePage.panel>

          <InvoicePage.panel
            :if={@expected.internal_note not in [nil, ""]}
            id="expected-invoice-internal-note"
            title={gettext("Internal description")}
          >
            <p class="text-sm wrap-anywhere whitespace-pre-line text-grey-900">
              {@expected.internal_note}
            </p>
          </InvoicePage.panel>
        </:right>
      </InvoicePage.columns>
    </div>
    """
  end

  attr :invoice, :map, required: true

  defp linked_invoice(assigns) do
    ~H"""
    <InvoicePage.proposal_card
      id="expected-invoice-card"
      accent="teal"
      name={@invoice.invoice_number || gettext("Invoice draft")}
      meta={gettext("Sale date: %{date}", date: @invoice.sale_date)}
      amount={@invoice.amount_due}
      stack
      flat
    >
      <:action>
        <.link
          id="expected-invoice-show-invoice"
          kind="button"
          variant="outline"
          size="small"
          navigate={
            if(@invoice.invoice_number,
              do: Navigation.sales_invoice_show_path(@invoice),
              else: Navigation.sales_invoice_edit_path(@invoice)
            )
          }
        >
          {if(@invoice.invoice_number, do: gettext("Show invoice"), else: gettext("Open draft"))}
        </.link>
      </:action>
    </InvoicePage.proposal_card>
    """
  end

  @impl true
  def handle_event("issue", _params, socket) do
    case WizardState.create_from_expected_invoice(socket.assigns.expected.id,
           scope: socket.assigns.ash_scope
         ) do
      {:ok, wizard} ->
        {:noreply,
         push_navigate(socket,
           to: Navigation.sales_invoice_creator_path(%{szkic_kreatora: wizard.id, krok: 4})
         )}

      {:error, error} ->
        {:noreply, socket |> reload() |> put_flash(:error, error_text(error))}
    end
  end

  def handle_event("skip", _params, socket),
    do: save(socket, &Invoicing.skip_expected_invoice/2, gettext("The forecast was skipped."))

  def handle_event("unskip", _params, socket),
    do: save(socket, &Invoicing.unskip_expected_invoice/2, gettext("The forecast is back on the invoice list."))

  def handle_event("follow_cycle", _params, socket),
    do: save(socket, &Invoicing.follow_recurring_invoice/2, gettext("The forecast follows the cycle again."))

  def handle_event("delete", _params, socket) do
    case Invoicing.destroy_expected_invoice(socket.assigns.expected,
           scope: socket.assigns.ash_scope
         ) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:success, gettext("The forecast was deleted."))
         |> push_navigate(to: socket.assigns.return_to || Navigation.invoices_list_path())}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, error_text(error))}
    end
  end

  @impl true
  def handle_info(%Broadcast{}, socket), do: {:noreply, reload(socket)}

  defp save(socket, action, message) do
    case action.(socket.assigns.expected, scope: socket.assigns.ash_scope, load: @loads) do
      {:ok, expected} ->
        {:noreply, socket |> assign_expected(expected) |> put_flash(:success, message)}

      {:error, error} ->
        {:noreply, socket |> reload() |> put_flash(:error, error_text(error))}
    end
  end

  # Another member may have deleted it, which leaves nothing to show.
  defp reload(socket) do
    case Invoicing.get_expected_invoice(socket.assigns.expected.id,
           scope: socket.assigns.ash_scope,
           load: @loads,
           not_found_error?: false
         ) do
      {:ok, nil} ->
        push_navigate(socket, to: socket.assigns.return_to || Navigation.invoices_list_path())

      {:ok, expected} ->
        assign_expected(socket, expected)
    end
  end

  defp assign_expected(socket, expected) do
    scope = socket.assigns.ash_scope
    expected = Ash.load!(expected, [:is_open], scope: scope)

    assign(socket,
      expected: expected,
      document: Document.build(expected, scope),
      occurrences: occurrences(expected, scope),
      differences: differences(expected)
    )
  end

  defp occurrences(%{recurring_invoice: nil}, _scope), do: []

  defp occurrences(expected, scope) do
    %{}
    |> Invoicing.list_expected_invoices!(
      scope: scope,
      load: Recurrence.loads(),
      page: false,
      query: [filter: [recurring_invoice_id: expected.recurring_invoice_id]]
    )
    |> Recurrence.recent(3)
  end

  # What a person changed, as {label, the cycle's value, the value now}.
  defp differences(%{edited_at: %DateTime{}, recurring_invoice: %{} = cycle} = expected) do
    planned = Occurrences.planned(cycle, expected.period)
    price = fn %{items: items} -> Enum.map_join(items, ", ", &price(&1, expected.currency)) end
    term = &ngettext("%{count} day", "%{count} days", &1.payment_days)

    for {label, show} <- [
          {gettext("Item"), fn %{items: items} -> Enum.map_join(items, ", ", & &1.name) end},
          {gettext("Net price"), price},
          {gettext("Amount"), &Money.to_string!(&1.amount)},
          {gettext("Planned issue date"), &Date.to_iso8601(&1.issue_date)},
          {gettext("Payment term"), term},
          {gettext("Account number"), &(&1.seller_account_number || gettext("Default account of the currency"))},
          {gettext("Internal description"), &(&1.internal_note || "–")}
        ],
        {before, now} = {show.(planned), show.(expected)},
        before != now,
        do: {label, before, now}
  end

  defp differences(_unchanged), do: []

  defp price(item, currency), do: currency |> Money.new(item.unit_price) |> Money.to_string!()

  defp issued_by_itself?(%{recurring_invoice: %{automatic_from: %Date{} = from}, issue_failure: nil, issue_date: date}),
    do: Date.after?(date, LocalDate.today()) and not Date.before?(date, from)

  defp issued_by_itself?(_by_hand), do: false

  defp issued?(%{sales_invoice: %{invoice_number: number}}), do: not is_nil(number)
  defp issued?(_expected), do: false

  defp status(%{sales_invoice: nil, skipped_at: nil, is_open: false}), do: gettext("Cycle paused")

  defp status(%{sales_invoice: nil, skipped_at: nil, edited_at: %DateTime{}}), do: gettext("Changed")

  defp status(%{sales_invoice: nil, skipped_at: nil, recurring_invoice: %{}}),
    do: pgettext("invoice forecast", "Recurring")

  defp status(%{sales_invoice: nil, skipped_at: nil}), do: gettext("Forecast")
  defp status(%{sales_invoice: nil}), do: gettext("Skipped")

  defp status(expected), do: if(issued?(expected), do: gettext("Invoice issued"), else: gettext("Invoice draft"))
end
