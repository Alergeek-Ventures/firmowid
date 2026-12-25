defmodule FirmowidWeb.Invoicing.CostInvoices.Views.Show do
  @moduledoc false
  use FirmowidWeb, :live_view

  alias Ash.Notifier.Notification
  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.SellerAccount
  alias FirmowidWeb.Analysis.Components.EntryCategories
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias Phoenix.Socket.Broadcast

  @detail_loads [
    :invoice_source,
    :is_deletable,
    :internal_note,
    :original_invoice,
    :correction_invoices,
    :latest_correction_invoice,
    :effective_amount,
    :effective_sale_date,
    :effective_due_date,
    :effective_seller,
    :effective_seller_display_name,
    :effective_seller_address,
    :effective_seller_nip,
    :effective_account_number,
    :effective_account_swift,
    :effective_payment_method,
    transactions: [:amount],
    blob: [:url],
    correction_invoices: [:internal_note, blob: [:url]]
  ]

  @impl true
  def mount(%{"id" => id} = params, _session, socket) do
    current_user = socket.assigns.current_user
    scope = socket.assigns.ash_scope
    return_to = Navigation.return_to_path(params["powrot_do"])

    cost_invoice = CostInvoice.by_id!(id, load: @detail_loads, scope: scope)

    if is_nil(cost_invoice.original_invoice) do
      if connected?(socket) do
        Endpoint.subscribe("cost_invoice:updated:#{current_user.member.organization_id}")
        EntityTag.subscribe(scope.tenant)
      end

      cost_invoice = Invoicing.hydrate_invoice_with_fa3_blob(cost_invoice)

      potential_transactions =
        InvoiceMatching.get_potential_transactions_for_invoice(cost_invoice, scope)

      socket =
        socket
        |> assign(:invoice, cost_invoice)
        |> assign(:potential_transactions, potential_transactions)
        |> assign(
          :previous_account_invoice,
          SellerAccount.previous_invoice_if_new(cost_invoice, scope)
        )
        |> assign(:current_user, current_user)
        |> assign(:return_to, return_to)
        |> assign(:open_document, Navigation.invoice_document_id(params))
        |> assign(:no_padding, true)
        |> assign(:page_title, gettext("Cost invoice"))

      {:ok, socket}
    else
      {:ok,
       redirect(socket,
         to:
           Navigation.invoice_document_path(
             cost_invoice.original_invoice,
             cost_invoice.id,
             return_to
           )
       )}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.live_component
      id="invoice-show"
      module={FirmowidWeb.Invoicing.Components.CostInvoiceDetails}
      invoice={@invoice}
      potential_transactions={@potential_transactions}
      previous_account_invoice={@previous_account_invoice}
      current_user={@current_user}
      return_to={@return_to}
      open_document={@open_document}
      scope={@ash_scope}
    />
    """
  end

  # Event handlers -----------------------------------------------------------

  @impl true
  def handle_event("toggle-invoicing", _params, socket) do
    scope = socket.assigns.ash_scope
    Invoicing.toggle_cost_invoice_skip!(socket.assigns.invoice, scope: scope)
    invoice = CostInvoice.by_id!(socket.assigns.invoice.id, load: @detail_loads, scope: scope)
    {:noreply, assign(socket, :invoice, invoice)}
  end

  @impl true
  def handle_event("pdf-download-error", _params, socket) do
    {:noreply, put_flash(socket, :error, gettext("Could not generate the PDF."))}
  end

  @impl true
  def handle_event("delete", _params, socket) do
    Invoicing.destroy_cost_invoice!(socket.assigns.invoice, scope: socket.assigns.ash_scope)

    {:noreply,
     socket
     |> put_flash(:info, gettext("The invoice has been deleted."))
     |> push_navigate(to: socket.assigns.return_to || Navigation.invoices_list_path())}
  end

  @impl true
  def handle_event("connect", %{"transaction_id" => tx_id}, socket) do
    case Invoicing.connect_cost_invoice_transactions(socket.assigns.invoice, [tx_id], scope: socket.assigns.ash_scope) do
      {:ok, _connected_invoice} ->
        invoice =
          CostInvoice.by_id!(socket.assigns.invoice.id,
            load: @detail_loads,
            scope: socket.assigns.ash_scope
          )

        potential_transactions =
          InvoiceMatching.get_potential_transactions_for_invoice(
            invoice,
            socket.assigns.ash_scope
          )

        {:noreply,
         socket
         |> assign(:invoice, invoice)
         |> assign(:potential_transactions, potential_transactions)}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not link the transaction."))}
    end
  end

  @impl true
  def handle_event("disconnect", _params, socket) do
    case Invoicing.disconnect_all_cost_invoice_transactions(socket.assigns.invoice,
           scope: socket.assigns.ash_scope
         ) do
      {:ok, _invoice} ->
        invoice =
          CostInvoice.by_id!(socket.assigns.invoice.id,
            load: @detail_loads,
            scope: socket.assigns.ash_scope
          )

        potential_transactions =
          InvoiceMatching.get_potential_transactions_for_invoice(
            invoice,
            socket.assigns.ash_scope
          )

        {:noreply,
         socket
         |> assign(:invoice, invoice)
         |> assign(:potential_transactions, potential_transactions)}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not unlink the transaction."))}
    end
  end

  @impl true
  def handle_info(
        %Broadcast{payload: %Notification{resource: CostInvoice, data: %{id: id}, action: %{name: action}}},
        %{assigns: %{invoice: %{id: id}}} = socket
      )
      when action in [:connect_transactions, :disconnect_transactions, :disconnect_all_transactions] do
    invoice = CostInvoice.by_id!(id, load: @detail_loads, scope: socket.assigns.ash_scope)

    potential_transactions =
      InvoiceMatching.get_potential_transactions_for_invoice(invoice, socket.assigns.ash_scope)

    {:noreply, assign(socket, invoice: invoice, potential_transactions: potential_transactions)}
  end

  def handle_info(:entity_tags_changed, socket) do
    EntryCategories.reload("invoice-categories")
    {:noreply, socket}
  end

  def handle_info(event, socket) do
    _ = event
    {:noreply, socket}
  end
end
