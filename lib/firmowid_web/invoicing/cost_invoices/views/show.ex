defmodule FirmowidWeb.Invoicing.CostInvoices.Views.Show do
  @moduledoc false
  use FirmowidWeb, :live_view

  alias Ash.Notifier.Notification
  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.Refund
  alias Firmowid.Invoicing.SellerAccount
  alias FirmowidWeb.Analysis.Components.EntryCategories
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Core.Toast
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias Phoenix.Socket.Broadcast

  require Ash.Query

  @detail_loads [
    :invoice_source,
    :is_deletable,
    :internal_note,
    :original_invoice,
    :correction_invoices,
    :latest_correction_invoice,
    :effective_amount,
    :effective_paid_before_issue,
    :outstanding_amount,
    :unpaid_rest,
    :transactions_join_assoc,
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

  # The page also tells what the seller still owes back.
  defp load_invoice!(id, scope), do: id |> CostInvoice.by_id!(load: @detail_loads, scope: scope) |> Refund.load(scope)

  @impl true
  def mount(%{"id" => id} = params, _session, socket) do
    current_user = socket.assigns.current_user
    scope = socket.assigns.ash_scope
    return_to = Navigation.return_to_path(params["powrot_do"])

    cost_invoice = load_invoice!(id, scope)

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
          :account_change,
          [cost_invoice] |> SellerAccount.changes(scope) |> Map.get(cost_invoice.id)
        )
        |> assign(
          :bank_connected?,
          Ash.load!(socket.assigns.current_org, :bank_connected?, scope: scope).bank_connected?
        )
        |> assign(:next_cost_toast, nil)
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
      account_change={@account_change}
      bank_connected?={@bank_connected?}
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
    invoice = load_invoice!(socket.assigns.invoice.id, scope)

    # Nothing is owed back on a skipped invoice, so its proposals change with it.
    socket =
      assign(socket,
        invoice: invoice,
        potential_transactions: InvoiceMatching.get_potential_transactions_for_invoice(invoice, scope)
      )

    if invoice.skip_invoicing do
      message =
        cond do
          socket.assigns.bank_connected? -> gettext("Invoice skipped.")
          Money.positive?(invoice.effective_amount) -> gettext("Refund confirmed.")
          true -> gettext("Invoice marked as paid.")
        end

      {:noreply, offer_next_cost(socket, message)}
    else
      {:noreply, withdraw_next_cost(socket)}
    end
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
     |> put_flash(:success, gettext("The invoice has been deleted."))
     |> push_navigate(to: socket.assigns.return_to || Navigation.invoices_list_path())}
  end

  @impl true
  def handle_event("connect", %{"transaction_id" => tx_id}, socket) do
    %{invoice: %{id: id} = invoice, ash_scope: scope} = socket.assigns

    with :ok <- still_proposed(socket, tx_id),
         {:ok, _connected_invoice} <-
           Invoicing.connect_cost_invoice_transactions(invoice, [tx_id], scope: scope) do
      invoice = load_invoice!(id, scope)

      {:noreply,
       socket
       |> assign(:invoice, invoice)
       |> assign(
         :potential_transactions,
         InvoiceMatching.get_potential_transactions_for_invoice(invoice, scope)
       )
       |> offer_next_cost(gettext("Payment matched."))}
    else
      {:gone, proposals} ->
        LiveToast.send_toast(
          :info,
          gettext("This proposal is no longer current. The list has been refreshed.")
        )

        {:noreply, assign(socket, :potential_transactions, proposals)}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not link the transaction."))}
    end
  end

  @impl true
  def handle_event("disconnect", %{"transaction_id" => id}, socket) do
    case Invoicing.disconnect_cost_invoice_transactions(socket.assigns.invoice, [id], scope: socket.assigns.ash_scope) do
      {:ok, _invoice} ->
        invoice =
          load_invoice!(socket.assigns.invoice.id, socket.assigns.ash_scope)

        potential_transactions =
          InvoiceMatching.get_potential_transactions_for_invoice(
            invoice,
            socket.assigns.ash_scope
          )

        {:noreply,
         socket
         |> assign(:invoice, invoice)
         |> assign(:potential_transactions, potential_transactions)
         |> withdraw_next_cost()}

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
    invoice = load_invoice!(id, socket.assigns.ash_scope)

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

  # This page hears only of its own invoice, so a sale may have taken a proposed refund since. A payment
  # is not asked about again: one may settle several invoices.
  defp still_proposed(%{assigns: %{potential_transactions: shown, ash_scope: scope}} = socket, tx_id) do
    if Enum.any?(shown, fn {it, _score} -> it.id == tx_id and Money.positive?(it.amount) end) do
      proposals =
        socket.assigns.invoice.id
        |> load_invoice!(scope)
        |> InvoiceMatching.get_potential_transactions_for_invoice(scope)

      if Enum.any?(proposals, fn {it, _score} -> it.id == tx_id end),
        do: :ok,
        else: {:gone, proposals}
    else
      :ok
    end
  end

  # A settled invoice ends one step of going through the costs: the toast leads to the next one.
  # After the last cost there is nowhere to lead, so no toast shows.
  defp offer_next_cost(socket, message) do
    case next_unmatched(socket.assigns.invoice, socket.assigns.ash_scope) do
      nil ->
        socket

      next ->
        path = Navigation.cost_invoice_show_path(next, socket.assigns.return_to)

        toast =
          LiveToast.send_toast(:success, message,
            action: fn assigns ->
              assigns = assign(assigns, :path, path)

              ~H"""
              <Toast.view_action navigate={@path} label={gettext("Next cost")} />
              """
            end
          )

        assign(socket, :next_cost_toast, toast)
    end
  end

  # The invoice is open again, so its toast no longer tells the truth.
  defp withdraw_next_cost(%{assigns: %{next_cost_toast: nil}} = socket), do: socket

  defp withdraw_next_cost(socket) do
    LiveToast.dismiss_toast(socket.assigns.next_cost_toast)
    assign(socket, :next_cost_toast, nil)
  end

  # The unmatched cost that follows this one in the invoice list, which puts newer costs first
  # and orders one day by id. The list has no undated costs, so they neither lead on nor are led to.
  # Costs that history reconciliation may still settle are left out.
  defp next_unmatched(%CostInvoice{issue_date: nil}, _scope), do: nil

  defp next_unmatched(%CostInvoice{id: id, issue_date: date}, scope) do
    later_in_list =
      Ash.Query.filter(
        CostInvoice,
        awaiting_history_reconciliation == false and
          (issue_date < ^date or (issue_date == ^date and id > ^id))
      )

    %{reconciliation: :pending, listing_sort: :newest, limit: 1}
    |> Invoicing.list_cost_invoices!(query: later_in_list, scope: scope)
    |> List.first()
  end
end
