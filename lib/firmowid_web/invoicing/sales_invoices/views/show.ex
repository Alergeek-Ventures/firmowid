defmodule FirmowidWeb.Invoicing.SalesInvoices.Views.Show do
  @moduledoc false
  use FirmowidWeb, :live_view

  alias Ash.Error.Invalid
  alias Ash.Notifier.Notification
  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.FailureReporter
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.Invoicing.Services.SalesInvoiceChain
  alias Firmowid.Invoicing.Services.SalesInvoiceSharing
  alias Firmowid.Ksef
  alias FirmowidUI.Components.Inputs
  alias FirmowidWeb.Analysis.Components.EntryCategories
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Invoicing.FormHelpers
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias Phoenix.Socket.Broadcast

  @item_calcs [:net_value, :vat_value, :gross_value]
  @detail_loads [
    :invoice_source,
    :net_value,
    :vat_value,
    :gross_value,
    :amount,
    :amount_due,
    :effective_amount,
    :effective_amount_due,
    :given_correction_shares,
    :settlement_entries,
    :is_deletable,
    :effective_buyer_display_name_label,
    :third_parties,
    sales_invoice_items: @item_calcs,
    corrections: [:amount, :email_deliveries, :third_parties, sales_invoice_items: @item_calcs],
    corrected_invoice: :corrections,
    email_deliveries: [],
    expected_invoice: :recurring_invoice,
    latest_correction: [:amount, :amount_due, :third_parties, sales_invoice_items: @item_calcs]
  ]

  @impl true
  def mount(%{"id" => id} = params, _session, socket) do
    current_user = socket.assigns.current_user

    scope = socket.assigns.ash_scope
    # The sales invoicing role does not see which transactions pay an invoice; reading them
    # would be forbidden.
    matching_visible? = Ash.can?({SalesInvoiceTransaction, :read}, scope)

    sales_invoice =
      case SalesInvoice.by_id(id, load: detail_loads(matching_visible?), scope: scope) do
        {:ok, invoice} ->
          invoice

        {:error, _} ->
          raise Ecto.NoResultsError,
            queryable: SalesInvoice
      end

    return_to = Navigation.return_to_path(params["powrot_do"])
    cancel_action = Navigation.sales_invoice_show_action(params)

    if SalesInvoice.correction?(sales_invoice) and
         not SalesInvoice.standalone_correction?(sales_invoice) do
      # A linked correction opens on the page of the invoice it corrects; a collective one has no single
      # original, so it has nothing to show and opening the creator would start a new draft.
      redirect_path =
        case sales_invoice.corrected_invoice do
          nil -> Navigation.invoices_list_path()
          invoice -> Navigation.invoice_document_path(invoice, sales_invoice.id, return_to)
        end

      {:ok, redirect(socket, to: redirect_path)}
    else
      potential_transactions = potential_transactions(sales_invoice, matching_visible?, scope)

      sales_invoice =
        then(sales_invoice, fn inv -> %{inv | corrections: SalesInvoiceChain.annotate(inv)} end)

      logo_url = Invoicing.get_logo_url(sales_invoice.organization_id, scope: scope)

      # Subscribe to KSeF status updates for live feedback
      Ksef.subscribe_ksef_status(current_user.member.organization_id)

      if connected?(socket),
        do: Endpoint.subscribe("sales_invoice:updated:#{current_user.member.organization_id}")

      if connected?(socket), do: EntityTag.subscribe(scope.tenant)

      socket =
        socket
        |> assign(:invoice, sales_invoice)
        |> assign(:logo_url, logo_url)
        |> assign(:matching_visible?, matching_visible?)
        |> assign(
          :bank_connected?,
          Ash.load!(socket.assigns.current_org, :bank_connected?, scope: scope).bank_connected?
        )
        |> assign(:potential_transactions, potential_transactions)
        |> assign(:preview_url, "")
        |> assign(:preview_type, :html)
        |> assign(:no_padding, true)
        |> assign(:page_title, gettext("Sales invoice"))
        |> assign(:return_to, return_to)
        |> assign(:cancel_action, cancel_action)
        |> assign(:open_document, Navigation.invoice_document_id(params))

      {:ok, socket}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.live_component
      id="invoice-show"
      module={FirmowidWeb.Invoicing.Components.SalesInvoiceDetails}
      invoice={@invoice}
      logo_url={@logo_url}
      preview_url={@preview_url}
      preview_type={@preview_type}
      show_vat_for_sales_invoice={@current_org.is_vat_payer}
      firmowid_branding={Invoicing.firmowid_branding?(@current_org)}
      potential_transactions={@potential_transactions}
      matching_visible?={@matching_visible?}
      bank_connected?={@bank_connected?}
      current_user={@current_user}
      return_to={@return_to}
      open_cancel_action={@cancel_action}
      open_document={@open_document}
      scope={@ash_scope}
    />
    """
  end

  @impl true
  def handle_event("toggle-invoicing", _params, socket) do
    %{invoice: invoice, ash_scope: scope} = socket.assigns

    result =
      if invoice.skip_invoicing,
        do: Invoicing.restore_sales_invoice(invoice, scope: scope),
        else: Invoicing.skip_sales_invoice(invoice, scope: scope)

    socket = assign(socket, :invoice, refresh_invoice(socket))

    case result do
      {:ok, _invoice} ->
        {:noreply, socket}

      {:error, %Invalid{} = error} ->
        {:noreply, put_flash(socket, :error, FormHelpers.error_text(error))}

      {:error, error} ->
        raise error
    end
  end

  @impl true
  def handle_event("pdf-download-error", _params, socket) do
    {:noreply, put_flash(socket, :error, gettext("Could not download the file."))}
  end

  @impl true
  def handle_event("delete", _params, socket) do
    case SalesInvoice.destroy(socket.assigns.invoice, scope: socket.assigns.ash_scope) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:success, gettext("The invoice has been deleted."))
         |> push_navigate(to: socket.assigns.return_to || Navigation.invoices_list_path())}

      {:error, _error} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("An invoice sent to KSeF cannot be deleted. Issue a correction invoice.")
         )}
    end
  end

  @impl true
  def handle_event("cancel", %{"correction_reason" => correction_reason} = params, socket) do
    arguments = %{
      correction_reason: correction_reason,
      confirm_corrected_buyer_vat_id: params["confirm_corrected_buyer_vat_id"] == "true"
    }

    # A new invoice fixing the buyer copies the chain's state from before the cancelling
    # correction zeroes it.
    copy_source_id =
      if params["mode"] == "cancel_and_new", do: latest_snapshot_id(socket)

    case SalesInvoice.cancel(socket.assigns.invoice.id, arguments, scope: socket.assigns.ash_scope) do
      {:ok, correction} ->
        {:noreply,
         socket
         |> put_flash(:success, cancellation_message(params["mode"]))
         |> push_navigate(
           to:
             cancellation_target(
               params["mode"],
               correction,
               copy_source_id,
               socket.assigns.return_to
             )
         )}

      {:error, %Invalid{errors: [%{message: message} = error | _rest]} = invalid}
      when is_binary(message) ->
        FailureReporter.report(
          invalid,
          :cancel,
          socket.assigns.ash_scope.tenant,
          socket.assigns.invoice.id
        )

        {:noreply, put_flash(socket, :error, Inputs.translate_error({message, Map.get(error, :vars, [])}))}

      {:error, error} ->
        raise error
    end
  end

  @impl true
  def handle_event("connect", %{"transaction_id" => tx_id}, socket) do
    case Invoicing.connect_sales_invoice_transactions(socket.assigns.invoice, [tx_id], scope: socket.assigns.ash_scope) do
      {:ok, _connected_invoice} ->
        {:noreply, assign_refreshed_invoice(socket)}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not link the transaction."))}
    end
  end

  @impl true
  def handle_event("disconnect", %{"transaction_id" => id}, socket) do
    case Invoicing.disconnect_sales_invoice_transactions(socket.assigns.invoice, [id], scope: socket.assigns.ash_scope) do
      {:ok, _invoice} ->
        {:noreply, assign_refreshed_invoice(socket)}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not unlink the transaction."))}
    end
  end

  @impl true
  def handle_event("create_share_link", _params, socket) do
    # Read the token afresh: someone may have revoked the link since this page loaded.
    invoice = refresh_invoice(socket)
    scope = socket.assigns.ash_scope

    # The same check that shows the copy icon to a member who may create a link.
    if invoice.share_token || Ash.can?({SalesInvoice, :revise}, socket.assigns.current_user) do
      {:ok, url} = SalesInvoiceSharing.get_share_url_for_sales_invoice(invoice, scope)
      updated_invoice = refresh_invoice(socket)

      {:noreply,
       socket
       |> assign(:invoice, updated_invoice)
       |> push_event("copy-to-clipboard", %{text: url})
       |> put_flash(:success, gettext("Link copied to the clipboard."))}
    else
      {:noreply,
       socket
       |> assign(:invoice, invoice)
       |> put_flash(:success, gettext("The invoice link has been revoked."))}
    end
  end

  @impl true
  def handle_event("revoke_share_link", _params, socket) do
    {:ok, _root_invoice} =
      SalesInvoiceSharing.revoke_share_url_for_sales_invoice(
        socket.assigns.invoice,
        socket.assigns.ash_scope
      )

    {:noreply,
     socket
     |> assign(:invoice, refresh_invoice(socket))
     |> put_flash(:success, gettext("The invoice link has been revoked."))}
  end

  defp cancellation_message("cancel_and_new"),
    do: gettext("The invoice was cancelled. We are opening a new one with a copy of it.")

  defp cancellation_message(_mode),
    do: gettext("A cancelling correction was issued and its submission to KSeF has started.")

  defp cancellation_target("cancel_and_new", _correction, copy_source_id, _return_to),
    do: Navigation.sales_invoice_creator_path(%{skopiuj: copy_source_id})

  defp cancellation_target(_mode, correction, _copy_source_id, return_to),
    do: Navigation.sales_invoice_summary_path(correction, return_to)

  defp latest_snapshot_id(socket) do
    socket.assigns.invoice
    |> Ash.load!(:effective_snapshot, scope: socket.assigns.ash_scope)
    |> Map.fetch!(:effective_snapshot)
    |> Map.fetch!(:id)
  end

  defp assign_refreshed_invoice(socket) do
    scope = socket.assigns.ash_scope
    invoice = refresh_invoice(socket)

    assign(socket,
      invoice: invoice,
      potential_transactions: potential_transactions(invoice, socket.assigns.matching_visible?, scope)
    )
  end

  defp potential_transactions(invoice, true = _matching_visible?, scope),
    do: InvoiceMatching.get_potential_transactions_for_invoice(invoice, scope)

  defp potential_transactions(_invoice, false = _matching_visible?, _scope), do: []

  defp refresh_invoice(socket) do
    %{invoice: %{id: id}, matching_visible?: matching_visible?, ash_scope: scope} = socket.assigns

    invoice =
      Invoicing.get_sales_invoice!(id, load: detail_loads(matching_visible?), scope: scope)

    %{invoice | corrections: SalesInvoiceChain.annotate(invoice)}
  end

  defp detail_loads(true = _matching_visible?),
    do: [:outstanding_amount, :transactions_join_assoc, {:transactions, [:amount]} | @detail_loads]

  defp detail_loads(false = _matching_visible?), do: @detail_loads

  @impl true
  def handle_info(
        %Broadcast{payload: %Notification{resource: SalesInvoice, data: %{id: id}, action: %{name: action}}},
        %{assigns: %{invoice: %{id: id}}} = socket
      )
      when action in [:connect_transactions, :disconnect_transactions, :disconnect_all_transactions] do
    {:noreply, assign_refreshed_invoice(socket)}
  end

  def handle_info(:entity_tags_changed, socket) do
    EntryCategories.reload("invoice-categories")
    {:noreply, socket}
  end

  # The invoice's state and the corrections it allows follow KSeF numbering its corrections too.
  def handle_info({:ksef_invoice_status, %{invoice_id: invoice_id, status: status}}, socket) do
    %{invoice: invoice} = socket.assigns

    cond do
      invoice.id == invoice_id ->
        {:noreply, socket |> assign(:invoice, refresh_invoice(socket)) |> ksef_status_flash(status)}

      Enum.any?(invoice.corrections, &(&1.id == invoice_id)) ->
        {:noreply, assign(socket, :invoice, refresh_invoice(socket))}

      true ->
        {:noreply, socket}
    end
  end

  def handle_info(_event, socket), do: {:noreply, socket}

  defp ksef_status_flash(socket, :submitted), do: put_flash(socket, :success, gettext("The invoice was sent to KSeF."))

  defp ksef_status_flash(socket, :failed), do: put_flash(socket, :error, gettext("Could not send the invoice to KSeF."))

  defp ksef_status_flash(socket, _status), do: socket
end
