defmodule FirmowidWeb.Inbox.Utilities.Decisions do
  @moduledoc """
  The decisions taken right from the inbox (`t:FirmowidWeb.Inbox.Utilities.Queue.Item.decision/0`).
  """

  use Gettext, backend: Firmowid.Gettext

  import FirmowidWeb.Invoicing.FormHelpers, only: [error_text: 1]

  alias Ash.Error.Invalid
  alias Firmowid.Blobs
  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.NeverInvoiced
  alias Firmowid.Payroll
  alias Firmowid.Payroll.Workers.EmployeeReminderWorker
  alias Firmowid.Taxes
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.LeaveRequest
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation

  @doc """
  Takes the decision and tells what came of it: `:done`, or `:settled` when someone else settled the
  matter since the page showed it, or when what comes of it is not known yet, as with a file being
  read again. After `:put_aside` the matter is still open and the item waits aside
  for that many days. After `:go` the page to continue on opens. `undo/3` takes back a `:skipped` one.
  """
  @spec take(Item.decision(), Ash.Scope.t()) ::
          {:done | :settled | :skipped, String.t()}
          | {:put_aside, pos_integer(), String.t()}
          | {:go, path :: String.t(), String.t()}
          | {:error, term()}
  def take(%{action: action, record_id: id}, scope) when action in [:accept_leave_request, :decline_leave_request] do
    case Timetracker.get_leave_request(id, scope: scope, not_found_error?: false) do
      {:ok, %LeaveRequest{status: :pending}} ->
        decide_leave_request(action, id, scope)

      {:ok, _decided_or_deleted} ->
        {:settled, gettext("This request is no longer waiting for a decision.")}

      {:error, error} ->
        {:error, error}
    end
  end

  # The item names the invoice and the recommended transaction. An invoice matched meanwhile
  # keeps its payment, and a transaction matched or skipped meanwhile stays as it is: the
  # connection would accept both, as one payment may settle several invoices.
  def take(%{action: :confirm_match, record_id: record_id}, scope) do
    [side, invoice_id, transaction_id] = String.split(record_id, ":")

    {get, connect} =
      case side do
        "cost" ->
          {&Invoicing.get_cost_invoice/2, &Invoicing.connect_cost_invoice_transactions/3}

        "sales" ->
          {&Invoicing.get_sales_invoice/2, &Invoicing.connect_sales_invoice_transactions/3}
      end

    pending_transaction? =
      Finances.list_transactions!(%{ids: [transaction_id], reconciliation: :pending},
        scope: scope
      ) != []

    case get.(invoice_id, scope: scope, load: [:reconciliation_status], not_found_error?: false) do
      {:ok, %{reconciliation_status: :pending} = invoice} when pending_transaction? ->
        case connect.(invoice, [transaction_id], scope: scope) do
          # A salary or an expected payment took the transaction since the check above. Another
          # invoice taking it in that instant is not caught, as on the invoice page.
          {:error, %Invalid{}} -> {:settled, gettext("Already settled.")}
          {:error, error} -> {:error, error}
          {:ok, _connected} -> {:done, gettext("Payment matched.")}
        end

      {:ok, _matched_or_deleted} ->
        {:settled, gettext("Already settled.")}

      {:error, error} ->
        {:error, error}
    end
  end

  # As above: a payment fulfilled or a transfer matched meanwhile stays as it is.
  def take(%{action: :confirm_expected_payment, record_id: record_id}, scope) do
    [expected_id, transaction_id] = String.split(record_id, ":")

    transactions =
      Finances.list_transactions!(%{ids: [transaction_id]},
        load: [:reconciliation_status],
        scope: scope
      )

    with {:ok, %{is_fulfilled: false} = expected} <-
           Finances.get_expected_transaction(expected_id,
             scope: scope,
             load: [:is_fulfilled],
             not_found_error?: false
           ),
         [%{reconciliation_status: status}] when status != :matched <- transactions,
         {:ok, _fulfilled} <-
           Finances.connect_expected_transaction_transactions(expected, [transaction_id], scope: scope) do
      {:done, gettext("Payment matched.")}
    else
      {:error, %Invalid{}} -> {:settled, gettext("Already settled.")}
      {:error, error} -> {:error, error}
      _fulfilled_or_matched -> {:settled, gettext("Already settled.")}
    end
  end

  # Skipping leaves a transaction matched meanwhile as it is.
  def take(%{action: :skip_transaction, record_id: id}, scope) do
    with {:ok, %{} = transaction} <-
           Finances.get_transaction(id, scope: scope, not_found_error?: false),
         {:ok, _skipped} <- Finances.skip_transaction_for_matching(transaction, scope: scope) do
      # At once, so that the payee's other recent transfers leave the inbox with this one.
      # TODO(design-review): provisional wording and place: the usual message after an answer;
      # alternative: a card in the inbox that names the payee and offers to undo it.
      if NeverInvoiced.answered?(transaction, InvoiceMatching.matcher_scope(scope.tenant)),
        do:
          {:done,
           gettext(
             "Transaction skipped. From now on Firmowid skips transfers to this recipient (%{name}) on its own.",
             name: transaction.creditor_name
           )},
        else: {:done, gettext("Transaction skipped.")}
    else
      {:ok, nil} -> {:settled, gettext("Already settled.")}
      {:error, %Invalid{}} -> {:settled, gettext("Already settled.")}
      {:error, error} -> {:error, error}
    end
  end

  def take(%{action: :skip_cost_invoice, record_id: id}, scope) do
    id
    |> Invoicing.get_cost_invoice(scope: scope, not_found_error?: false)
    |> skip_invoice(&Invoicing.skip_cost_invoice(&1, scope: scope))
  end

  def take(%{action: :skip_sales_invoice, record_id: id}, scope) do
    id
    |> Invoicing.get_sales_invoice(scope: scope, not_found_error?: false)
    |> skip_invoice(&Invoicing.skip_sales_invoice(&1, scope: scope))
  end

  # A pro forma an invoice was made from meanwhile is kept, as its page keeps it.
  def take(%{action: :delete_pro_forma, record_id: id}, scope) do
    with {:ok, %{sales_invoice_id: nil} = pro_forma} <-
           Invoicing.get_pro_forma(id, scope: scope, not_found_error?: false),
         :ok <- Invoicing.destroy_pro_forma(pro_forma, scope: scope) do
      {:done, gettext("The pro forma was deleted.")}
    else
      {:ok, _deleted_or_invoiced} -> {:settled, gettext("Already settled.")}
      {:error, error} -> {:error, error}
    end
  end

  # Issued, skipped, changed or paused meanwhile, or not valid as an invoice: the message says which.
  def take(%{action: :issue_expected_invoice, record_id: id, seen_updated_at: seen}, scope) do
    case Invoicing.issue_expected_invoice(id, %{seen_updated_at: seen}, scope: scope) do
      {:ok, invoice} ->
        {:done, gettext("Invoice %{number} was issued.", number: invoice.invoice_number)}

      {:error, %Invalid{} = error} ->
        {:settled, error_text(error)}

      {:error, error} ->
        {:error, error}
    end
  end

  def take(%{action: :skip_expected_invoice, record_id: id}, scope) do
    with {:ok, %{} = expected} <-
           Invoicing.get_expected_invoice(id, scope: scope, not_found_error?: false),
         {:ok, _skipped} <- Invoicing.skip_expected_invoice(expected, scope: scope) do
      {:done, gettext("The forecast was skipped.")}
    else
      {:ok, nil} -> {:settled, gettext("Already settled.")}
      {:error, %Invalid{}} -> {:settled, gettext("Already settled.")}
      {:error, error} -> {:error, error}
    end
  end

  # The cycle begins with the client's last invoice; its id and the day of issue make the record id.
  def take(%{action: action, record_id: record_id}, scope)
      when action in [:add_recurring_invoice, :add_and_change_recurring_invoice] do
    [invoice_id, day] = String.split(record_id, ":")

    case Invoicing.repeat_invoice(invoice_id, %{issue_day: String.to_integer(day)}, scope: scope) do
      {:ok, cycle} when action == :add_and_change_recurring_invoice ->
        {:go, InvoicingNavigation.recurring_invoice_path(cycle.id), gettext("The cycle was added.")}

      {:ok, _cycle} ->
        {:done, gettext("The cycle was added. Its forecasts are on the invoice list.")}

      {:error, %Invalid{} = error} ->
        {:settled, error_text(error)}

      {:error, error} ->
        {:error, error}
    end
  end

  # Fulfilled or dropped since the page showed it, the expectation is no longer waiting.
  def take(%{action: :drop_expected_payment, record_id: id}, scope) do
    with {:ok, %{} = expected} <-
           Finances.get_expected_transaction(id, scope: scope, not_found_error?: false),
         :ok <- Finances.destroy_manual_expected_transaction(expected, scope: scope) do
      {:done, gettext("Firmowid no longer expects this payment.")}
    else
      {:ok, nil} -> {:settled, gettext("Already settled.")}
      {:error, %Invalid{}} -> {:settled, gettext("Already settled.")}
      {:error, error} -> {:error, error}
    end
  end

  def take(%{action: :read_file_again, record_id: id}, scope) do
    with {:ok, %{} = file} <-
           Blobs.get_unread_cost_file(id, scope: scope, not_found_error?: false),
         {:ok, _waiting} <- Blobs.read_cost_file_again(file, scope: scope) do
      {:settled, gettext("The file was added to the processing queue again.")}
    else
      {:ok, nil} -> {:settled, gettext("Already settled.")}
      {:error, %Invalid{}} -> {:settled, gettext("Already settled.")}
      {:error, error} -> {:error, error}
    end
  end

  # A year saved meanwhile stays as it is. The settings are read and checked again, except against
  # the transfers, which only the queue compares.
  def take(%{action: :repeat_tax_year, record_id: year}, scope) do
    year = String.to_integer(year)

    with {:ok, nil} <- Taxes.get_tax_year(year + 1, scope: scope, not_found_error?: false),
         {:ok, tax_year} <- Taxes.get_tax_year(year, scope: scope, load: [:legal_form, :partners]),
         {:ok, _created} <- repeat_tax_year(tax_year, scope) do
      {:done, gettext("Changes saved.")}
    else
      {:ok, _saved_meanwhile} -> {:settled, gettext("Already settled.")}
      # Someone else saved the year since the check above.
      {:error, %Invalid{}} -> {:settled, gettext("Already settled.")}
      {:error, error} -> {:error, error}
    end
  end

  def take(%{action: :remind_about_contract, record_id: id}, scope), do: remind(:contract, id, scope)

  def take(%{action: :remind_about_payout_details, record_id: id}, scope), do: remind(:payout_details, id, scope)

  @doc "Takes back the `:skipped` decision of that name, so Firmowid looks for the invoice's payment again."
  @spec undo(String.t(), String.t(), Ash.Scope.t()) :: :ok
  def undo("skip_cost_invoice", id, scope) do
    with %{} = invoice <- Invoicing.get_cost_invoice!(id, scope: scope, not_found_error?: false),
         do: Invoicing.restore_cost_invoice!(invoice, scope: scope)

    :ok
  end

  def undo("skip_sales_invoice", id, scope) do
    with %{} = invoice <- Invoicing.get_sales_invoice!(id, scope: scope, not_found_error?: false),
         do: Invoicing.restore_sales_invoice!(invoice, scope: scope)

    :ok
  end

  # An invoice matched or skipped meanwhile stays as it is, and its toast offers no undo.
  defp skip_invoice({:ok, %{skip_invoicing: false} = invoice}, skip) do
    case skip.(invoice) do
      {:ok, _skipped} -> {:skipped, gettext("Invoice skipped.")}
      {:error, %Invalid{}} -> {:settled, gettext("Already settled.")}
      {:error, error} -> {:error, error}
    end
  end

  defp skip_invoice({:ok, _deleted_or_skipped}, _skip), do: {:settled, gettext("Already settled.")}

  defp skip_invoice({:error, error}, _skip), do: {:error, error}

  defp repeat_tax_year(tax_year, scope) do
    if Taxes.repeatable?(tax_year, scope),
      do: tax_year |> Taxes.next_year_params() |> Taxes.create_tax_year(scope: scope),
      else: {:error, :not_repeatable}
  end

  defp remind(about, record_id, scope) do
    case Payroll.remind_employee(about, record_id, scope: scope) do
      {:ok, :sent} ->
        {:put_aside, EmployeeReminderWorker.interval_days(),
         gettext("Reminder sent. This comes back in a few days if nothing changes.")}

      {:ok, :sent_recently} ->
        {:settled, gettext("This reminder already went out in the last few days.")}

      {:error, error} ->
        {:error, error}
    end
  end

  defp decide_leave_request(:accept_leave_request, id, scope) do
    with {:ok, _accepted} <- Timetracker.accept_leave_request(id, scope: scope),
         do: {:done, gettext("The request has been approved.")}
  end

  defp decide_leave_request(:decline_leave_request, id, scope) do
    with {:ok, _declined} <- Timetracker.decline_leave_request(id, scope: scope),
         do: {:done, gettext("The request has been rejected.")}
  end
end
