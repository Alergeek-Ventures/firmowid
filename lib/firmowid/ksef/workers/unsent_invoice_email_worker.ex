defmodule Firmowid.Ksef.Workers.UnsentInvoiceEmailWorker do
  @moduledoc """
  E-mails the person who issued an invoice that KSeF does not have after two hours, or the
  company's admins when no person issued it or that person can no longer open it
  (`Firmowid.Ksef.UnsentInvoiceEmail`).

  `Firmowid.Ksef.Workers.SubmissionWorker` schedules it in two cases:

    * a final failure (`"failure"`), two hours ahead. The job then looks at the invoice again and
      sends nothing when it was accepted, sent again, issued outside KSeF or deleted. A correction
      issued online is deleted when it fails, so its case belongs to the invoice it corrected: a
      correction issued since closes it.
    * an invoice KSeF has not confirmed for two hours: `"waiting"`, or `"disconnected"` when the
      company's connection ended, so nobody can ask KSeF about it.

  A company gets one e-mail about a case, however many times the invoice fails: the attempt it was
  about is marked (`SalesInvoiceKsefSubmission.mark_emailed`), and the case ends when KSeF accepts
  the invoice. One more may precede it, that the invoice waits: it says there is nothing to do, so
  a later refusal must not stay unsaid, and neither must a connection that ended since. After an
  e-mail about a failure or the connection none says that the invoice waits.

  While the Ministry of Finance announces an outage, an e-mail about something only KSeF can
  finish waits for its end: sending again would fail, and the outage is news of its own.
  """

  use Oban.Worker,
    queue: :notification_emails,
    max_attempts: 5

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core
  alias Firmowid.Core.User
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceKsefSubmission
  alias Firmowid.Ksef
  alias Firmowid.Ksef.SubmissionInfo
  alias Firmowid.Ksef.UnsentInvoiceEmail
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query

  @wait_hours 2
  @outage_recheck_seconds 3600

  # An invoice waiting longer has had its chance for the e-mail, also when it waited already
  # before this worker existed. Oban keeps the finished job, which prevents a second one, longer.
  @waiting_window_hours 24

  # The release before this worker runs jobs beside the new one for about a minute.
  @deploy_overlap_seconds 300

  @doc "Schedules the check of an invoice whose submission finally failed; pass it as it was before it was withdrawn."
  @spec schedule_after_failure(SalesInvoice.t(), Ash.UUID.t() | nil) :: Oban.Job.t()
  def schedule_after_failure(%SalesInvoice{} = invoice, issued_by) do
    {case_id, deleted?} = case_of(invoice)

    insert!(
      %{
        case: "failure",
        organization_id: invoice.organization_id,
        invoice_id: case_id,
        deleted_correction: deleted?,
        issued_by: issued_by
      },
      schedule_in: {@wait_hours, :hours},
      # The check that already waits also covers this failure, for the person who issued it last.
      unique: [
        period: :infinity,
        keys: [:case, :invoice_id, :deleted_correction],
        states: [:scheduled, :available, :retryable]
      ],
      replace: [scheduled: [:args], available: [:args], retryable: [:args]]
    )
  end

  @doc "Schedules the e-mail about an invoice sent at `sent_at` that KSeF still has not confirmed, once it waits long."
  @spec schedule_if_waiting_long(SalesInvoice.t(), DateTime.t(), Ash.UUID.t() | nil) :: :ok
  def schedule_if_waiting_long(%SalesInvoice{} = invoice, sent_at, issued_by) do
    if DateTime.diff(DateTime.utc_now(), sent_at, :hour) in @wait_hours..@waiting_window_hours do
      connected? = Ksef.connected?(scope(invoice.organization_id, :sales_invoice_processor))

      insert!(
        %{
          case: if(connected?, do: "waiting", else: "disconnected"),
          organization_id: invoice.organization_id,
          invoice_id: invoice.id,
          session_reference: invoice.ksef_session_reference_number,
          sent_at: sent_at,
          issued_by: issued_by
        },
        schedule_in: @deploy_overlap_seconds,
        # That it waits is worth saying only when nothing else was said about the invoice.
        unique: [
          period: :infinity,
          keys: if(connected?, do: [:invoice_id], else: [:case, :invoice_id]),
          states: :successful
        ]
      )
    end

    :ok
  end

  defp insert!(args, opts), do: args |> new(opts) |> Firmowid.Oban.insert!(skip_organization_id: true)

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{args: %{"case" => "failure", "organization_id" => organization_id} = args}) do
    scope = scope(organization_id, :sales_invoice_processor)

    with {:ok, failures} <- open_failures({args["invoice_id"], args["deleted_correction"]}, scope),
         {:ok, attempt} <- last_failure(failures),
         {:ok, invoice, place} <- unsent_invoice(args, attempt, scope),
         :ok <- no_outage(attempt.cause, scope) do
      notice = %{
        cause: attempt.cause,
        attempt: attempt,
        place: place,
        number: attempt.invoice_number,
        correction?: args["deleted_correction"] or invoice.is_correction,
        corrected_number: if(args["deleted_correction"], do: invoice.invoice_number),
        buyer: attempt.buyer_name,
        connected?: Ksef.connected?(scope),
        sent_at: attempt.submitted_at
      }

      with :ok <- deliver(notice, invoice, args["issued_by"], scope) do
        SalesInvoiceKsefSubmission.mark_emailed!(attempt, scope: scope)
        :ok
      end
    end
  end

  def perform(%Oban.Job{args: %{"case" => waiting, "organization_id" => organization_id} = args})
      when waiting in ["waiting", "disconnected"] do
    scope = scope(organization_id, :sales_invoice_processor)
    connected? = Ksef.connected?(scope)
    {:ok, sent_at, _offset} = DateTime.from_iso8601(args["sent_at"])

    with :ok <- same_connection(waiting, connected?),
         {:ok, invoice} <- waiting_invoice(args, scope),
         {:ok, failures} <- open_failures(case_of(invoice), scope),
         :ok <- not_emailed(failures),
         :ok <- no_outage(if(connected?, do: :ksef, else: :connection), scope) do
      deliver(
        %{
          cause: if(connected?, do: :waiting, else: :connection),
          attempt: nil,
          place: :ksef,
          number: invoice.invoice_number,
          correction?: invoice.is_correction,
          corrected_number: nil,
          buyer: invoice.effective_buyer_display_name_label,
          connected?: connected?,
          sent_at: sent_at
        },
        invoice,
        args["issued_by"],
        scope
      )
    end
  end

  # The next hourly check of the invoice schedules the e-mail that is true now.
  defp same_connection("waiting", true), do: :ok
  defp same_connection("disconnected", false), do: :ok
  defp same_connection(_case, _connected?), do: {:cancel, :connection_changed}

  # A correction issued online is deleted when it fails, so its case belongs to the invoice it corrected.
  defp case_of(%{is_correction: true, ksef_offline_xml: nil} = correction), do: {correction.corrected_invoice_id, true}

  defp case_of(invoice), do: {invoice.id, false}

  # The final failures since KSeF last accepted the document, the latest first.
  defp open_failures({id, deleted_correction?}, scope) do
    query =
      if deleted_correction?,
        do:
          Ash.Query.filter(
            SalesInvoiceKsefSubmission,
            corrected_invoice_id == ^id and (is_nil(sales_invoice_id) or outcome == :accepted)
          ),
        else: Ash.Query.filter(SalesInvoiceKsefSubmission, submitted_invoice_id == ^id)

    with {:ok, attempts} <- query |> Ash.Query.sort(submitted_at: :desc) |> Ash.read(scope: scope) do
      {:ok, attempts |> Enum.take_while(&(&1.outcome != :accepted)) |> Enum.reject(& &1.will_retry)}
    end
  end

  defp last_failure([]), do: {:cancel, :accepted}

  defp last_failure([last | _] = failures), do: with(:ok <- not_emailed(failures), do: {:ok, last})

  defp not_emailed(failures), do: if(Enum.any?(failures, & &1.emailed_at), do: {:cancel, :already_emailed}, else: :ok)

  # The invoice the e-mail leads to and where the unsent document is now.
  defp unsent_invoice(%{"deleted_correction" => true, "invoice_id" => id}, attempt, scope) do
    later =
      Ash.Query.filter(
        SalesInvoice,
        corrected_invoice_id == ^id and is_confirmed and inserted_at > ^attempt.submitted_at
      )

    with {:ok, %SalesInvoice{} = corrected} <- get_invoice(id, scope),
         {:ok, false} <- Ash.exists(later, scope: scope) do
      {:ok, corrected, :deleted}
    else
      {:ok, nil} -> {:cancel, :deleted}
      {:ok, true} -> {:cancel, :issued_again}
      {:error, _error} = error -> error
    end
  end

  defp unsent_invoice(%{"invoice_id" => id}, _attempt, scope) do
    with {:ok, invoice} <- get_invoice(id, scope) do
      cond do
        is_nil(invoice) -> {:cancel, :deleted}
        not SubmissionInfo.failed?(SubmissionInfo.for_invoice(invoice)) -> {:cancel, :sent_again}
        SubmissionInfo.awaiting_ksef?(invoice) -> {:ok, invoice, :offline}
        true -> {:ok, invoice, :draft}
      end
    end
  end

  defp waiting_invoice(%{"invoice_id" => id, "session_reference" => session_reference}, scope) do
    case get_invoice(id, scope) do
      {:ok,
       %{
         ksef_number: nil,
         ksef_exemption: nil,
         locked_at: %DateTime{},
         ksef_session_reference_number: ^session_reference
       } = invoice} ->
        {:ok, invoice}

      {:ok, _answered_sent_again_or_deleted} ->
        {:cancel, :answered}

      {:error, _error} = error ->
        error
    end
  end

  defp get_invoice(id, scope) do
    SalesInvoice.by_id(id,
      scope: scope,
      load: [:is_correction, :effective_buyer_display_name_label],
      not_found_error?: false
    )
  end

  defp no_outage(:ksef, scope) do
    with {:ok, %{announced_now: announced}} <- Ksef.outage_status(nil, scope: scope) do
      # When the Ministry's service does not answer, an outage is not known, so it holds nothing.
      if announced in ["no_outage_now", "unknown"],
        do: :ok,
        else: {:snooze, @outage_recheck_seconds}
    end
  end

  defp no_outage(_cause, _scope), do: :ok

  defp deliver(notice, invoice, issued_by, scope) do
    with {:ok, organization} <- Core.get_organization(scope.tenant, scope: scope),
         {:ok, issuer?, recipients} <- recipients(issued_by, scope) do
      notice =
        Map.merge(notice, %{
          invoice_id: invoice.id,
          assistant?: PlanCatalog.includes?(organization.billing_plan, :assistant),
          issuer?: issuer?
        })

      with {:ok, _emails} <- UnsentInvoiceEmail.deliver(recipients, organization, notice), do: :ok
    end
  end

  # An employee has no access to invoices, so a person who became one does not get the e-mail.
  defp recipients(issued_by, scope) do
    scope = scope(scope.tenant, :ksef_digest)

    with {:ok, []} <- issuer(issued_by, scope),
         {:ok, admins} <- Core.list_users(%{status: :active, role: :admin}, scope: scope) do
      {:ok, false, admins}
    else
      {:ok, [_issuer] = recipients} -> {:ok, true, recipients}
      {:error, _error} = error -> error
    end
  end

  defp issuer(nil, _scope), do: {:ok, []}

  defp issuer(id, scope) do
    query = Ash.Query.filter(User, id == ^id and member.role != :employee)
    Core.list_users(%{status: :active}, query: query, scope: scope)
  end

  defp scope(organization_id, role),
    do: %Scope{actor: %SystemActor{org_id: organization_id, role: role}, tenant: organization_id}
end
