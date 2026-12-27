defmodule FirmowidWeb.Invoicing.ExpectedInvoices.Views.Show do
  @moduledoc "The page of an expected invoice: how it will look, and issuing, skipping or deleting it."
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Badge
  import FirmowidWeb.DesignSystem.Components.Menu
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.ExpectedInvoice.Document
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.LocalDate
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Invoicing.Components.InvoiceDetails
  alias FirmowidWeb.Invoicing.Components.InvoicePage
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias Phoenix.Socket.Broadcast

  @loads [:buyer_display_name_label, sales_invoice: [:amount_due]]

  @impl true
  def mount(%{"id" => id} = params, _session, socket) do
    scope = socket.assigns.ash_scope

    case Invoicing.get_expected_invoice(id, scope: scope, load: @loads) do
      {:ok, expected} ->
        # Deleting a draft reopens the forecast it was made from without updating it.
        if connected?(socket) do
          for topic <-
                ~w(expected_invoice:updated expected_invoice:destroyed sales_invoice:updated sales_invoice:destroyed),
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
          <.menu
            :if={@can_write?}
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
            <.menu_item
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
              <% true -> %>
                <InvoicePage.panel_text>
                  {gettext(
                    "This is a forecast: it has no number, is not in KSeF and does not count as a sale. You check the invoice before it is issued."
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
    assign(socket, expected: expected, document: Document.build(expected, scope))
  end

  defp issued?(%{sales_invoice: %{invoice_number: number}}), do: not is_nil(number)
  defp issued?(_expected), do: false

  defp status(%{sales_invoice: nil, skipped_at: nil}), do: gettext("Forecast")
  defp status(%{sales_invoice: nil}), do: gettext("Skipped")

  defp status(expected), do: if(issued?(expected), do: gettext("Invoice issued"), else: gettext("Invoice draft"))

  defp error_text(error) do
    error
    |> Ash.Error.to_error_class()
    |> Map.get(:errors, [])
    |> Enum.map(&{Map.get(&1, :message), Map.get(&1, :vars, [])})
    |> Enum.reject(fn {message, _vars} -> message in [nil, ""] end)
    |> Enum.map_join(", ", &FirmowidUI.Components.Inputs.translate_error/1)
    |> case do
      "" -> gettext("Something went wrong. Try again.")
      text -> text
    end
  end
end
