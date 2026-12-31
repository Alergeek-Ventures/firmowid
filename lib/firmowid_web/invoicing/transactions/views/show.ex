defmodule FirmowidWeb.Invoicing.Transactions.Views.Show do
  @moduledoc """
  Transaction details page with source account information and invoice matching.
  """

  use FirmowidWeb, :live_view

  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [guard_upload_progress: 2]

  alias Ash.Notifier.Notification
  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Blobs.Blob
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CollectivePayment
  alias Firmowid.Payroll
  alias FirmowidWeb.Analysis.Components.EntryCategories
  alias FirmowidWeb.Assistant.Utilities.Navigation, as: AssistantNavigation
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Core.Toast
  alias FirmowidWeb.Invoicing.Components.CostInvoiceUpload
  alias FirmowidWeb.Invoicing.Components.InvoicePage
  alias FirmowidWeb.Invoicing.Transactions.Components.ShowComponents
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias Phoenix.LiveView.JS
  alias Phoenix.Socket.Broadcast

  require Ash.Query

  @sales_invoice_loads [
    :effective_amount_due,
    :outstanding_amount,
    :effective_buyer_display_name_label,
    :issue_date,
    :invoice_number,
    sales_invoice_items: [:name]
  ]

  @cost_invoice_loads [
    :invoice_source,
    :effective_amount,
    :effective_paid_before_issue,
    :outstanding_amount,
    :unpaid_rest,
    :transactions_join_assoc,
    :effective_seller_display_name,
    :issue_date,
    :invoice_identifier
  ]

  @transaction_loads [
    :bank_account,
    :direction,
    :signed_amount,
    :has_salary?,
    :has_delegation?,
    :has_refunded_transaction?,
    :reconciliation_status,
    :counterparty_display_name,
    :unassigned_amount,
    :overpaid?,
    :cost_invoices_join_assoc,
    :sales_invoices_join_assoc,
    :refunded_transaction,
    :refunds
  ]

  @impl true
  def mount(_params, _session, socket) do
    can_upload? = Ash.can?({CostInvoice, :create}, socket.assigns.ash_scope)

    if connected?(socket) do
      organization_id = socket.assigns.current_org.id
      Endpoint.subscribe("transaction:updated:#{organization_id}")
      Endpoint.subscribe("sales_invoice:updated:#{organization_id}")
      Endpoint.subscribe("cost_invoice:updated:#{organization_id}")
      Endpoint.subscribe("expected_transaction:updated:#{organization_id}")
      EntityTag.subscribe(organization_id)

      if can_upload? do
        Endpoint.subscribe("cost_invoice:created:#{organization_id}")
        Endpoint.subscribe("blob:updated:#{organization_id}")
        Endpoint.subscribe("blob:destroyed:#{organization_id}")
      end
    end

    socket =
      socket
      |> assign(:no_padding, true)
      |> assign(:page_title, gettext("Transaction"))
      |> assign(:return_to, nil)
      |> assign(:salary_admin?, socket.assigns.current_user.member.role == :admin)
      |> assign(:can_upload?, can_upload?)
      |> assign(processing_blobs_count: 0)
      |> assign(:unlinked_invoices, nil)

    socket =
      if can_upload? do
        allow_upload(
          socket,
          :file,
          [progress: guard_upload_progress(&handle_progress/3, :ash_scope)] ++
            CostInvoiceUpload.upload_options()
        )
      else
        socket
      end

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"id" => id} = params, _url, socket) do
    scope = socket.assigns.ash_scope
    transaction = reload_transaction(id, scope)
    return_to = Navigation.return_to_path(params["powrot_do"])

    {:noreply,
     socket
     |> assign(:return_to, return_to)
     |> assign(:unlinked_invoices, nil)
     |> assign_transaction(transaction)}
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(
        assigns,
        :category?,
        not assigns.transaction.has_salary? and
          assigns.transaction.reconciliation_status in [:matched, :skipped]
      )

    # :uploads exists only for members who may upload.
    assigns =
      assign(
        assigns,
        :uploading_now,
        assigns.processing_blobs_count + uploads_in_flight(assigns[:uploads])
      )

    ~H"""
    <div id="transaction-show" class="relative flex flex-1 flex-col">
      <ShowComponents.header transaction={@transaction} />

      <InvoicePage.columns phone_flow>
        <:left>
          <ShowComponents.details
            transaction={@transaction}
            scope={@ash_scope}
            category?={@category?}
            uploading={@uploading_now}
          />
        </:left>
        <:right>
          <ShowComponents.matching
            transaction={@transaction}
            return_to={@return_to}
            assistant?={AssistantNavigation.available?(@current_org)}
            can_skip?={Ash.can?({Transaction, :set_skip_invoicing}, @current_user)}
            invoice_suggestions={@invoice_suggestions}
            collective={@collective}
            salary_suggestions={@salary_suggestions}
            delegation_suggestions={@delegation_suggestions}
            refund_suggestions={@refund_suggestions}
            next_invoice={@next_invoice}
            salary_admin?={@salary_admin?}
            gross_salary_amount={@gross_salary_amount}
            expected_salary_amount={@expected_salary_amount}
            payout_variant={@salary_payout_variant}
          >
            <:invoice_search :if={@invoice_search?}>
              <ShowComponents.invoice_search transaction={@transaction} />
            </:invoice_search>
            <:invoice_upload :if={@can_upload? and @transaction.direction == :expense}>
              <ShowComponents.invoice_upload
                upload={@uploads.file}
                locked?={@uploading_now > 0}
              />
            </:invoice_upload>
          </ShowComponents.matching>
          <ShowComponents.description
            transaction={@transaction}
            can_write={Ash.can?({Transaction, :update_internal_note}, @current_user)}
          />
        </:right>
      </InvoicePage.columns>

      <%!-- A file dropped anywhere on the page goes where the upload button sends it, when
           the page offers the button, and while files are still on their way the page takes
           no more, as the button does. --%>
      <CostInvoiceUpload.drop_overlay
        :if={
          @can_upload? and @transaction.direction == :expense and
            ShowComponents.offers_invoice_upload?(@transaction) and @uploading_now == 0
        }
        upload={@uploads.file}
        class="inset-0"
      />
    </div>
    """
  end

  @impl true
  def handle_event("save_internal_note", %{"internal_note" => note}, socket) do
    transaction =
      Transaction.update_internal_note!(socket.assigns.transaction, note, scope: socket.assigns.ash_scope)

    {:noreply,
     assign(socket, :transaction, %{
       socket.assigns.transaction
       | internal_note: transaction.internal_note
     })}
  end

  def handle_event("toggle-invoicing", _params, socket) do
    scope = socket.assigns.ash_scope
    transaction = socket.assigns.transaction

    Finances.set_transaction_skip_invoicing!(
      transaction,
      %{skip_invoicing: !transaction.skip_invoicing},
      scope: scope
    )

    {:noreply, assign_transaction(socket, reload_transaction(transaction.id, scope))}
  end

  def handle_event("unlink_all", _params, socket) do
    transaction = socket.assigns.transaction
    scope = socket.assigns.ash_scope

    linked = Invoicing.invoice_links(transaction)

    case Invoicing.disconnect_transaction_from_all_invoices(transaction, scope) do
      {:ok, _transaction} ->
        socket = assign_transaction(socket, reload_transaction(transaction.id, scope))
        {:noreply, offer_undo(socket, linked)}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not unlink the invoices."))}
    end
  end

  # Relinks exactly the invoices that were unlinked from this transaction, or none of them.
  def handle_event(
        "undo_unlink",
        _params,
        %{assigns: %{unlinked_invoices: {transaction_id, [_ | _] = linked}, transaction: %{id: transaction_id}}} = socket
      ) do
    transaction = socket.assigns.transaction
    scope = socket.assigns.ash_scope

    case Invoicing.restore_invoice_links(transaction.id, linked, scope) do
      # When something was linked meanwhile, the page shows that instead: the unlinking is no longer the last word.
      {:ok, _restored_or_linked_meanwhile} ->
        {:noreply,
         socket
         |> assign(:unlinked_invoices, nil)
         |> assign_transaction(reload_transaction(transaction.id, scope))}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not link this transaction to the invoice."))}
    end
  end

  def handle_event("undo_unlink", _params, socket), do: {:noreply, socket}

  def handle_event("connect_invoice", %{"invoice_id" => invoice_id}, socket) do
    result =
      case offered_invoice(socket, invoice_id) do
        nil ->
          {:error, :unknown_invoice}

        invoice ->
          connect_invoice_transaction(
            invoice,
            socket.assigns.transaction.id,
            socket.assigns.ash_scope
          )
      end

    case result do
      {:ok, _invoice} ->
        {:noreply,
         socket
         |> assign(:unlinked_invoices, nil)
         |> assign_transaction(reload_transaction(socket.assigns.transaction.id, socket.assigns.ash_scope))}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not link this transaction to the invoice."))}
    end
  end

  def handle_event("settle_collective", _params, socket) do
    %{transaction: transaction, ash_scope: scope} = socket.assigns

    # The user agreed to the split on the page; some invoices may have been settled since it opened.
    pending =
      for {:sales, id, _part} <- split_links(collective_payment(transaction, scope)), do: id

    invoices =
      Enum.filter(split_links(socket.assigns.collective), fn {:sales, id, _part} ->
        id in pending
      end)

    case Invoicing.connect_transaction_to_invoices(transaction.id, invoices, scope) do
      {:ok, _invoices} ->
        {:noreply, assign_transaction(socket, reload_transaction(transaction.id, scope))}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not link this transaction to the invoice."))}
    end
  end

  def handle_event("upload", _params, socket) do
    {:noreply,
     socket
     |> CostInvoiceUpload.cancel_rejected()
     |> assign_upload_counts()}
  end

  def handle_event("connect_salary", %{"member_id" => member_id, "month" => month}, socket) do
    result =
      Finances.connect_transaction_salary(
        socket.assigns.transaction,
        %{salary_member_id: member_id, salary_month: month},
        scope: socket.assigns.ash_scope
      )

    case result do
      {:ok, transaction} ->
        {:noreply, assign_transaction(socket, reload_transaction(transaction.id, socket.assigns.ash_scope))}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not link this transaction to a salary."))}
    end
  end

  def handle_event("disconnect_salary", _params, socket) do
    case Finances.disconnect_transaction_salary(socket.assigns.transaction, %{}, scope: socket.assigns.ash_scope) do
      {:ok, transaction} ->
        {:noreply, assign_transaction(socket, reload_transaction(transaction.id, socket.assigns.ash_scope))}

      {:error, _error} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Could not unlink this transaction from the salary.")
         )}
    end
  end

  def handle_event("connect_delegation", %{"delegation_id" => delegation_id, "payment" => payment}, socket) do
    result =
      Finances.connect_transaction_delegation(
        socket.assigns.transaction,
        %{delegation_id: delegation_id, delegation_payment: payment},
        scope: socket.assigns.ash_scope
      )

    case result do
      {:ok, transaction} ->
        {:noreply, assign_transaction(socket, reload_transaction(transaction.id, socket.assigns.ash_scope))}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not link this transaction to a business trip."))}
    end
  end

  def handle_event("connect_refund", %{"transaction_id" => overpaid_id}, socket) do
    %{transaction: transaction, ash_scope: scope} = socket.assigns

    case Finances.connect_transaction_refund(transaction, overpaid_id, scope: scope) do
      {:ok, _transaction} ->
        {:noreply, assign_transaction(socket, reload_transaction(transaction.id, scope))}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, gettext("Could not link this transfer to the overpayment."))}
    end
  end

  def handle_event("disconnect_refund", _params, socket) do
    %{transaction: transaction, ash_scope: scope} = socket.assigns
    Finances.disconnect_transaction_refund!(transaction, scope: scope)

    {:noreply, assign_transaction(socket, reload_transaction(transaction.id, scope))}
  end

  def handle_event("disconnect_delegation", _params, socket) do
    case Finances.disconnect_transaction_delegation(socket.assigns.transaction, %{}, scope: socket.assigns.ash_scope) do
      {:ok, transaction} ->
        {:noreply, assign_transaction(socket, reload_transaction(transaction.id, socket.assigns.ash_scope))}

      {:error, _error} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("Could not unlink this transaction from the business trip.")
         )}
    end
  end

  @impl true
  def handle_info(
        %Broadcast{payload: %Notification{resource: Transaction, data: %{id: id}}},
        %{assigns: %{transaction: %{id: id}}} = socket
      ) do
    {:noreply, assign_transaction(socket, reload_transaction(id, socket.assigns.ash_scope))}
  end

  def handle_info(%Broadcast{payload: %Notification{resource: resource, action: %{name: action}}}, socket)
      when resource in [SalesInvoice, CostInvoice] and
             action in [:connect_transactions, :disconnect_transactions, :disconnect_all_transactions] do
    {:noreply,
     assign_transaction(
       socket,
       reload_transaction(socket.assigns.transaction.id, socket.assigns.ash_scope)
     )}
  end

  # The assistant fulfils an expected payment with a transaction (which one the notification does
  # not say), or takes one back: only the expected payments shown here matter then.
  def handle_info(
        %Broadcast{payload: %Notification{resource: ExpectedTransaction, action: %{name: :connect_transactions}}},
        socket
      ) do
    {:noreply,
     assign_transaction(
       socket,
       reload_transaction(socket.assigns.transaction.id, socket.assigns.ash_scope)
     )}
  end

  def handle_info(
        %Broadcast{payload: %Notification{resource: ExpectedTransaction, action: %{name: action}, data: %{id: id}}},
        socket
      )
      when action in [:disconnect_transactions, :destroy] do
    if id in Enum.map(socket.assigns.transaction.expected_transactions, & &1.id) do
      {:noreply,
       assign_transaction(
         socket,
         reload_transaction(socket.assigns.transaction.id, socket.assigns.ash_scope)
       )}
    else
      {:noreply, socket}
    end
  end

  # A new invoice, such as one uploaded here, may be among the suggestions.
  def handle_info(%Broadcast{payload: %Notification{resource: CostInvoice, action: %{type: :create}}}, socket) do
    {:noreply, assign_transaction(socket, socket.assigns.transaction)}
  end

  def handle_info(%Broadcast{payload: %Notification{resource: Blob} = notification}, socket) do
    CostInvoiceUpload.toast_failure(notification)
    {:noreply, assign_upload_counts(socket)}
  end

  def handle_info(:entity_tags_changed, socket) do
    EntryCategories.reload("transaction-categories")
    {:noreply, socket}
  end

  def handle_info(%Broadcast{}, socket), do: {:noreply, socket}

  defp handle_progress(:file, _entry, socket) do
    # A file that failed in the browser would otherwise hold back the others and keep the upload locked.
    socket = CostInvoiceUpload.cancel_rejected(socket)

    socket =
      case uploaded_entries(socket, :file) do
        {[_ | _] = entries, []} ->
          CostInvoiceUpload.consume_for_transaction(
            socket,
            entries,
            socket.assigns.transaction.id
          )

          assign_upload_counts(socket)

        _in_progress ->
          socket
      end

    {:noreply, socket}
  end

  # Only a transaction still waiting for its invoice can be given one by hand.
  defp assign_invoice_search(socket, transaction) do
    resource = if transaction.direction == :expense, do: CostInvoice, else: SalesInvoice

    search? =
      transaction.reconciliation_status == :pending and
        Ash.can?({resource, :connect_transactions}, socket.assigns.ash_scope)

    assign(socket, :invoice_search?, search?)
  end

  # A proposal, or an invoice chosen in the search window, also one that another transfer paid in part.
  defp offered_invoice(socket, id) do
    %{invoice_suggestions: suggestions, invoice_search?: search?, ash_scope: scope} =
      socket.assigns

    offered = Enum.map(suggestions, &elem(&1, 0)) ++ List.wrap(socket.assigns.next_invoice)

    case Enum.find(offered, &(&1.id == id)) do
      %{} = invoice ->
        invoice

      nil when search? ->
        searched_invoice(socket.assigns.transaction.direction, id, scope)

      nil ->
        nil
    end
  end

  defp searched_invoice(:expense, id, scope) do
    %{ids: [id], merge_corrections: true}
    |> Invoicing.list_cost_invoices!(scope: scope)
    |> List.first()
  end

  defp searched_invoice(:income, id, scope) do
    %{ids: [id], submission: :confirmed}
    |> Invoicing.list_sales_invoices!(
      query: Ash.Query.filter(SalesInvoice, do: SalesInvoice.payable_filter()),
      scope: scope
    )
    |> List.first()
  end

  # A proposed refund holds the values of the document behind it (`Matching.Refund.shown/1`), so the
  # invoice itself is read again.
  defp connect_invoice_transaction(%CostInvoice{id: id}, transaction_id, scope) do
    with {:ok, invoice} <- Invoicing.get_cost_invoice(id, scope: scope),
         do: Invoicing.connect_cost_invoice_transactions(invoice, [transaction_id], scope: scope)
  end

  defp connect_invoice_transaction(%SalesInvoice{} = invoice, transaction_id, scope) do
    Invoicing.connect_sales_invoice_transactions(invoice, [transaction_id], scope: scope)
  end

  # The files still on their way from this page: one that failed or was rejected does not hold the upload.
  defp uploads_in_flight(%{file: upload}), do: Enum.count(upload.entries, &(&1.valid? and not &1.done?))

  defp uploads_in_flight(_no_upload), do: 0

  # The proposals are only the pairs the matching filter accepts: when an unlinked invoice is not among
  # them, nothing on the page brings it back, so the toast offers to undo.
  defp offer_undo(socket, linked) do
    proposed =
      MapSet.new(socket.assigns.invoice_suggestions, fn {invoice, _score} -> invoice.id end)

    if Enum.all?(linked, &(elem(&1, 1) in proposed)) do
      assign(socket, :unlinked_invoices, nil)
    else
      LiveToast.send_toast(
        :success,
        ngettext(
          "Invoice unlinked. You can still undo this if you like.",
          "Invoices unlinked. You can still undo this if you like.",
          length(linked)
        ),
        action: fn assigns ->
          ~H"""
          <Toast.undo_action on_click={JS.push("undo_unlink")} />
          """
        end
      )

      assign(socket, :unlinked_invoices, {socket.assigns.transaction.id, linked})
    end
  end

  # Only the files sent from this transaction's page count: another transaction's upload must not lock this one.
  defp assign_upload_counts(socket) do
    CostInvoiceUpload.assign_counts(socket, transaction_id: socket.assigns.transaction.id)
  end

  # The linked invoices and expected payments also tell how each came to be linked to this very transaction.
  defp transaction_loads(id) do
    match = [transaction_match: %{transaction_id: id}]

    [
      {:cost_invoices, @cost_invoice_loads ++ match},
      {:sales_invoices, @sales_invoice_loads ++ match},
      # An expected payment, such as a tax forecast or an invoice paid on issue, fulfilled by this transaction.
      {:expected_transactions, [{:sales_invoices, @sales_invoice_loads} | match]}
      | @transaction_loads
    ]
  end

  defp reload_transaction(id, scope) do
    Finances.get_transaction!(id,
      load: [
        {:salary_member, [:user, :display_name]},
        {:delegation, [:expenses, member: [:user, :display_name]]}
        | transaction_loads(id)
      ],
      scope: scope
    )
  end

  defp assign_transaction(socket, transaction) do
    scope = socket.assigns.ash_scope

    salary =
      if socket.assigns.salary_admin? and transaction.salary_member_id do
        %{
          member_id: transaction.salary_member_id,
          active_at: Date.end_of_month(transaction.salary_month)
        }
        |> Payroll.list_salaries!(
          load: [
            monthly_amount: [month: transaction.salary_month],
            payout_estimates: [month: transaction.salary_month]
          ],
          scope: scope
        )
        |> List.first()
      end

    estimate =
      salary &&
        Firmowid.Payroll.UserSalary.Calculations.PayoutEstimates.closest(
          salary.payout_estimates,
          transaction.amount
        )

    salary_suggestions =
      if socket.assigns.salary_admin? do
        Finances.suggest_transaction_salaries!(transaction.id, scope: scope).suggestions
      else
        []
      end

    socket
    |> assign(:transaction, transaction)
    |> assign_invoice_search(transaction)
    |> assign(:delegation_suggestions, delegation_suggestions(socket, transaction))
    |> assign(:gross_salary_amount, if(salary, do: salary.monthly_amount))
    |> assign(:expected_salary_amount, if(estimate, do: estimate.amount))
    |> assign(:salary_payout_variant, if(estimate, do: estimate.variant))
    |> assign(
      :invoice_suggestions,
      InvoiceMatching.get_potential_invoices_for_transaction(transaction, scope)
    )
    |> assign(:salary_suggestions, salary_suggestions)
    |> assign(:refund_suggestions, refund_suggestions(transaction, scope))
    |> assign(:next_invoice, InvoiceMatching.next_invoice_for_overpayment(transaction, scope))
    |> assign(:collective, collective_payment(transaction, scope))
    |> then(&if(&1.assigns.can_upload?, do: assign_upload_counts(&1), else: &1))
  end

  defp split_links(nil), do: []
  defp split_links(proposal), do: CollectivePayment.links(proposal)

  # Someone may have matched the transfer to something else than its title names.
  defp collective_payment(%{expected_transactions: []} = transaction, scope) do
    linked = MapSet.new(transaction.sales_invoices ++ transaction.cost_invoices, & &1.id)

    with {:ok, %{lines: lines} = proposal} <- CollectivePayment.propose(transaction, scope),
         true <- MapSet.subset?(linked, MapSet.new(lines, & &1.invoice.id)) do
      proposal
    else
      _none_or_other_invoices -> nil
    end
  end

  defp collective_payment(_transaction, _scope), do: nil

  defp refund_suggestions(transaction, scope) do
    if Ash.can?({Transaction, :refund_suggestions}, scope),
      do: Finances.suggest_transaction_refunds!(transaction.id, scope: scope),
      else: []
  end

  defp delegation_suggestions(%{assigns: %{salary_admin?: true, ash_scope: scope}}, transaction),
    do: Finances.suggest_transaction_delegations!(transaction.id, scope: scope).suggestions

  defp delegation_suggestions(_socket, _transaction), do: []
end
