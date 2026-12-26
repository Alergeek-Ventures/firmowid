defmodule FirmowidWeb.Invoicing.ProFormas.Views.Show do
  @moduledoc "The page of a pro forma: its document, the e-mail to the client and the invoice made from it."
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Menu
  import FirmowidWeb.Invoicing.ProFormas.Components.ProFormaStatus
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.ProFormaInvoice.Document
  alias Firmowid.Invoicing.RecommendationThresholds
  alias Firmowid.Invoicing.SalesInvoice.EmailRecipientEligibility
  alias Firmowid.Invoicing.SalesInvoiceTransaction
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

    case Invoicing.get_pro_forma(id, scope: scope, load: @loads) do
      {:ok, pro_forma} ->
        if connected?(socket), do: Endpoint.subscribe("pro_forma_invoice:updated:#{scope.tenant}")

        {:ok,
         socket
         |> assign(:page_title, gettext("Pro forma"))
         |> assign(:no_padding, true)
         |> assign(:return_to, Navigation.return_to_path(params["powrot_do"]))
         |> assign(:can_write?, Ash.can?({pro_forma, :link_invoice}, scope))
         # The sales invoicing role issues invoices without seeing payments.
         |> assign(:can_match?, Ash.can?({SalesInvoiceTransaction, :create}, scope))
         |> assign(:logo_url, Invoicing.get_logo_url(scope.tenant, scope: scope))
         |> assign_pro_forma(pro_forma)}

      {:error, _not_found} ->
        raise Ecto.NoResultsError, queryable: ProFormaInvoice
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="pro-forma-show" class="flex flex-col">
      <InvoicePage.band
        accent="teal"
        pale
        number={@pro_forma.number}
        title={@pro_forma.buyer_display_name_label}
        return_to={@return_to}
      >
        <:actions>
          <.link
            id="pro-forma-download"
            kind="button"
            variant="ghost"
            redirect={Navigation.pro_forma_pdf_path(@pro_forma)}
            download
          >
            <Lucideicons.download /> {gettext("Download")}
          </.link>
          <.menu
            :if={@can_write?}
            id="pro-forma-actions"
            label={gettext("More actions")}
            panel_class="w-70"
            trigger_class="size-9 text-grey-900 [&>svg]:size-5"
          >
            <.menu_item
              id="delete-pro-forma"
              tone="danger"
              description={
                gettext("The pro forma disappears for good. An invoice created from it stays.")
              }
              phx-click="delete"
              data-confirm={gettext("Delete pro forma %{number}?", number: @pro_forma.number)}
            >
              {gettext("Delete")}
            </.menu_item>
          </.menu>
        </:actions>
        <:summary>
          <InvoicePage.summary_item label={pgettext("sales invoice settlement", "Amount due")} first>
            <InvoicePage.summary_amount accent="teal" amount={@pro_forma.amount} />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item label={gettext("Issue date")}>
            <InvoicePage.summary_value value={@pro_forma.issue_date} />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item label={gettext("Payment due date")}>
            <InvoicePage.summary_value
              value={@pro_forma.due_date}
              note={
                if(is_nil(@pro_forma.sales_invoice),
                  do: InvoicePage.days_note(@pro_forma.due_date, LocalDate.today())
                )
              }
            />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item label={gettext("Status")}>
            <div><.pro_forma_status pro_forma={@pro_forma} /></div>
          </InvoicePage.summary_item>
        </:summary>
      </InvoicePage.band>

      <InvoicePage.columns>
        <:left>
          <%!-- The document is the panel: its own sheet needs no title and no frame around it. --%>
          <section
            id="pro-forma-document"
            aria-label={gettext("Pro forma")}
            class="overflow-hidden rounded-sm bg-white"
          >
            <InvoiceDetails.scalable_invoice_preview
              id={"preview-#{@pro_forma.id}"}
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
            :if={@can_write? or @pro_forma.sales_invoice}
            id="pro-forma-invoice"
            title={@invoice_label}
          >
            <%= cond do %>
              <% @pro_forma.sales_invoice -> %>
                <.linked_invoice invoice={@pro_forma.sales_invoice} />
              <% @transfers == [] -> %>
                <InvoicePage.panel_text>
                  {gettext(
                    "Has the client paid? The invoice takes its details from the pro forma and today's sale date. You check it before it is sent to KSeF."
                  )}
                </InvoicePage.panel_text>
                <.button
                  id="create-invoice-from-pro-forma"
                  type="button"
                  variant="primary"
                  accent="teal"
                  class="self-start"
                  phx-click="create_invoice"
                  phx-disable-with={gettext("Processing...")}
                >
                  {if(@current_org.is_vat_payer,
                    do: gettext("Create VAT invoice"),
                    else: gettext("Create invoice")
                  )}
                </.button>
              <% true -> %>
                <.paid_by_transfer transfers={@transfers} />
            <% end %>
          </InvoicePage.panel>

          <InvoicePage.panel id="pro-forma-email" title={gettext("Email to the client")}>
            <p
              id="pro-forma-email-status"
              role="status"
              class={[
                "text-sm",
                if(@pro_forma.email_status == :failed, do: "text-brick-700", else: "text-grey-700")
              ]}
            >
              {email_status_text(@pro_forma, @recipient)}
            </p>
            <%!-- Works while an e-mail is being sent, in case its job was lost; a queued job is not doubled. --%>
            <.button
              :if={@can_write? and match?({:ok, _email}, @recipient)}
              id="send-pro-forma"
              type="button"
              variant="outline"
              class="self-start"
              phx-click="send_email"
              phx-disable-with={gettext("Sending...")}
              data-confirm={
                gettext("Send pro forma %{number} to %{email}?",
                  number: @pro_forma.number,
                  email: elem(@recipient, 1)
                )
              }
            >
              <Lucideicons.send />
              {if(@pro_forma.email_status in [:sent, :failed],
                do: gettext("Send again"),
                else: gettext("Send as PDF")
              )}
            </.button>
          </InvoicePage.panel>

          <InvoicePage.panel
            :if={@pro_forma.internal_note not in [nil, ""]}
            id="pro-forma-internal-note"
            title={gettext("Internal description")}
          >
            <p class="text-sm wrap-anywhere whitespace-pre-line text-grey-900">
              {@pro_forma.internal_note}
            </p>
          </InvoicePage.panel>
        </:right>
      </InvoicePage.columns>
    </div>
    """
  end

  attr :transfers, :list,
    required: true,
    doc: "transactions with how well each matches, the best first"

  defp paid_by_transfer(assigns) do
    assigns =
      assign(assigns, :best, RecommendationThresholds.highest_green_index(assigns.transfers))

    ~H"""
    <InvoicePage.panel_text>
      {gettext(
        "Did one of these payments pay the pro forma? The invoice takes its sale date from the payment, and today's date as the issue date."
      )}
    </InvoicePage.panel_text>
    <div id="pro-forma-transfers" class="flex flex-col gap-4">
      <InvoicePage.transfer_card
        :for={{{transaction, score}, index} <- Enum.with_index(@transfers)}
        id={"potential-transaction-#{transaction.id}"}
        accent="teal"
        transaction={transaction}
        name={transaction.debtor_name}
        score={score}
        highest_green={@best == index}
        stack
        flat
      >
        <:action>
          <.button
            type="button"
            variant={if(@best == index, do: "primary", else: "outline")}
            accent="teal"
            size="small"
            phx-click="create_invoice"
            phx-value-transaction_id={transaction.id}
            phx-disable-with={gettext("Processing...")}
          >
            {gettext("Create invoice")}
          </.button>
        </:action>
      </InvoicePage.transfer_card>
    </div>
    <div class="border-t border-grey-100 pt-4">
      <InvoicePage.option_row>
        {gettext("Paid another way? The invoice will have today's sale date.")}
        <:control>
          <.button
            id="create-invoice-from-pro-forma"
            type="button"
            variant="outline"
            size="small"
            phx-click="create_invoice"
            phx-disable-with={gettext("Processing...")}
          >
            {gettext("Create without a payment")}
          </.button>
        </:control>
      </InvoicePage.option_row>
    </div>
    """
  end

  attr :invoice, :map, required: true

  defp linked_invoice(assigns) do
    ~H"""
    <InvoicePage.proposal_card
      id="pro-forma-invoice-card"
      accent="teal"
      name={@invoice.invoice_number || gettext("Invoice draft")}
      meta={gettext("Sale date: %{date}", date: @invoice.sale_date)}
      amount={@invoice.amount_due}
      stack
      flat
    >
      <:action>
        <.link
          id="pro-forma-show-invoice"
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
  def handle_event("create_invoice", params, socket) do
    case WizardState.create_from_pro_forma(
           socket.assigns.pro_forma.id,
           Map.take(params, ["transaction_id"]),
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

  def handle_event("send_email", _params, socket) do
    case Invoicing.send_pro_forma_email(socket.assigns.pro_forma,
           scope: socket.assigns.ash_scope,
           load: @loads
         ) do
      {:ok, pro_forma} -> {:noreply, assign_pro_forma(socket, pro_forma)}
      {:error, error} -> {:noreply, put_flash(socket, :error, error_text(error))}
    end
  end

  def handle_event("delete", _params, socket) do
    case Invoicing.destroy_pro_forma(socket.assigns.pro_forma, scope: socket.assigns.ash_scope) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:success, gettext("The pro forma was deleted."))
         |> push_navigate(to: socket.assigns.return_to || Navigation.invoices_list_path())}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, error_text(error))}
    end
  end

  @impl true
  def handle_info(%Broadcast{topic: "pro_forma_invoice:updated:" <> _tenant}, socket), do: {:noreply, reload(socket)}

  # Another member may have deleted it; the page then keeps showing what it had.
  defp reload(socket) do
    case Invoicing.get_pro_forma(socket.assigns.pro_forma.id,
           scope: socket.assigns.ash_scope,
           load: @loads,
           not_found_error?: false
         ) do
      {:ok, nil} -> socket
      {:ok, pro_forma} -> assign_pro_forma(socket, pro_forma)
    end
  end

  defp assign_pro_forma(socket, pro_forma) do
    document = Document.from_pro_forma(pro_forma)

    assign(socket,
      pro_forma: pro_forma,
      document: document,
      transfers: transfers(socket, pro_forma, document),
      invoice_label:
        if(socket.assigns.current_org.is_vat_payer,
          do: gettext("VAT invoice"),
          else: gettext("Invoice")
        ),
      recipient: EmailRecipientEligibility.fetch_valid_recipient_email(document, socket.assigns.ash_scope)
    )
  end

  # The transfers that may have paid a pro forma no invoice was made from.
  defp transfers(%{assigns: %{can_match?: true, ash_scope: scope}}, %{sales_invoice: nil}, document),
    do: InvoiceMatching.get_potential_transactions_for_invoice(document, scope)

  defp transfers(_socket, _pro_forma, _document), do: []

  defp email_status_text(%{email_status: :sending}, _recipient), do: gettext("Sending the pro forma…")

  defp email_status_text(%{email_status: :sent} = pro_forma, _recipient) do
    gettext("Sent to %{email} on %{date}.",
      email: pro_forma.emailed_to,
      date: pro_forma.emailed_at |> LocalDate.of() |> Firmowid.Cldr.Date.to_string!(format: :long)
    )
  end

  defp email_status_text(%{email_status: :failed}, _recipient),
    do: gettext("The pro forma could not be sent. Check the client's address and send it again.")

  defp email_status_text(_pro_forma, {:ok, email}), do: gettext("We will send the PDF to %{email}.", email: email)

  defp email_status_text(_pro_forma, {:error, _reason, _email}),
    do: gettext("We do not have the client's email address. You can download the PDF and send it yourself.")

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
