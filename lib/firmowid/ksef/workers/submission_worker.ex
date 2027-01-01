defmodule Firmowid.Ksef.Workers.SubmissionWorker do
  @moduledoc """
  Handles sales invoice submission to KSeF.

  This worker manages the full submission lifecycle:
  1. "submit" action: Opens session, encrypts and sends invoice, closes session, schedules verification
  2. "verify" action: Polls for KSeF number until invoice is fully processed

  Each invoice gets its own session (one session per invoice).

  A numbered invoice must not remain outside KSeF. When a submission finally fails,
  a correction is deleted and any other invoice returns to an unnumbered draft.

  An invoice issued in offline24 mode is already in the buyer's hands, so it never returns to
  a draft: its submission sends the document frozen at issue and keeps trying, at most hourly,
  for about eight days, past the next business day even across a long holiday weekend.

  Two jobs may exist for one invoice, for example when the user sends an invoice again that already
  waits for a resend. Starting to send marks the invoice with the job's id, so only one of them
  sends it; the other is cancelled, and neither it nor a late verification unlocks the invoice.

  Every attempt is recorded as a `SalesInvoiceKsefSubmission` where it ends: when KSeF accepts or
  refuses the invoice, and when the sending fails, whether or not it is tried again.

  A final failure, and an invoice KSeF has not confirmed for two hours, schedule an e-mail to
  the person who issued the invoice (`Firmowid.Ksef.Workers.UnsentInvoiceEmailWorker`), whose id
  the jobs carry as `issued_by`; it is empty when no person issued it.
  """
  use Oban.Worker,
    queue: :ksef_submissions,
    max_attempts: 3

  alias Ash.Error.Changes.StaleRecord
  alias Ash.Error.Invalid
  alias Firmowid.ErrorKind
  alias Firmowid.Invoicing.FailureReporter
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceKsefSubmission
  alias Firmowid.Ksef
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.Services.ApiClient
  alias Firmowid.Ksef.Services.InvoiceRenderer
  alias Firmowid.Ksef.SubmissionFailure
  alias Firmowid.Ksef.Workers.SessionWorker
  alias Firmowid.Ksef.Workers.UnsentInvoiceEmailWorker
  alias Firmowid.Ksef.Workers.UpoWorker
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Logger

  @verify_snooze_seconds 10
  # How many times an invoice KSeF cancelled on its side (status 550) is sent again.
  @max_resends 3
  @resend_delay_seconds 60
  @max_verify_snooze_count 360
  @recheck_after_seconds 3600
  @offline_max_attempts 200

  @doc """
  Builds the job that sends an invoice to KSeF, with the attempts its issue mode allows.
  """
  @spec new_submission(SalesInvoice.t(), map(), keyword()) :: Oban.Job.changeset()
  def new_submission(%SalesInvoice{} = invoice, args, opts \\ []) do
    opts =
      if offline?(invoice),
        do: Keyword.put(opts, :max_attempts, @offline_max_attempts),
        else: opts

    args
    |> Map.merge(%{"action" => "submit", "sales_invoice_id" => invoice.id})
    |> new(opts)
  end

  # Oban's default doubles the wait without a limit, which would leave an offline24 invoice
  # untried for days; past an hour every retry waits an hour.
  @impl Oban.Worker
  def backoff(%Oban.Job{attempt: attempt}), do: min(15 + 2 ** attempt, @recheck_after_seconds)

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{args: %{"action" => action, "organization_id" => organization_id} = args} = job) do
    actor = %SystemActor{org_id: organization_id, role: :sales_invoice_processor}
    scope = %Scope{actor: actor, tenant: organization_id}

    case action do
      "submit" -> submit_invoice(args, job, scope)
      "verify" -> verify_invoice(args, job, scope)
    end
  end

  defp submit_invoice(%{"sales_invoice_id" => sales_invoice_id}, job, scope) do
    Logger.info("Starting KSeF submission for sales invoice #{sales_invoice_id}")

    with {:ok, invoice} <- load_invoice(sales_invoice_id, scope),
         {:ok, invoice} <- lock_invoice(invoice, job, scope),
         {:ok, result} <- do_ksef_submission(invoice, scope) do
      handle_submission_success(result, sales_invoice_id, job)
    else
      {:resume_verification, invoice, session_reference, invoice_reference} ->
        schedule_verification(invoice.id, session_reference, invoice_reference, job)
        Logger.info("Resumed KSeF verification for sales invoice #{invoice.id}")

      # KSeF has the invoice, or another job is sending it and tells how that ends.
      {:error, :invoice_already_submitted = reason} ->
        FailureReporter.report(reason, :ksef_submission, scope.tenant, sales_invoice_id)
        {:cancel, reason}

      {:error, reason} when reason in [:invoice_not_found, :invoice_is_draft] ->
        FailureReporter.report(reason, :ksef_submission, scope.tenant, sales_invoice_id)
        Ksef.broadcast_ksef_status(scope.tenant, sales_invoice_id, :failed)
        {:cancel, reason}

      {:error, reason} = error ->
        handle_submission_error(sales_invoice_id, reason, job, scope, error)
    end
  end

  # Handles the actual KSeF API interaction (session, render, send).
  # Returns {:ok, result} or {:error, reason}. Catches exceptions from render_fa3 and the token cache.
  defp do_ksef_submission(invoice, scope) do
    invoice_xml = document(invoice, scope)

    with {:ok, access_token} <- SessionWorker.get_access_token(scope.tenant),
         {:ok, session_data} <- ApiClient.open_online_session(access_token),
         {:ok, invoice} <-
           persist_session_reference(invoice, session_data.session_reference, scope),
         {:ok, invoice_reference} <-
           ApiClient.send_invoice(
             access_token,
             session_data,
             invoice_xml,
             offline?(invoice),
             invoice.ksef_rejected_offline_hash
           ),
         {:ok, _invoice} <- persist_invoice_reference(invoice, invoice_reference, scope) do
      close_session(access_token, session_data.session_reference, invoice)
      {:ok, {session_data.session_reference, invoice_reference}}
    end
  rescue
    e -> {:error, {:exception, e, __STACKTRACE__}}
  end

  # An offline24 invoice's document was fixed when it was issued: its hash is in the codes
  # printed on it, so it is sent exactly as frozen.
  defp document(%SalesInvoice{ksef_offline_xml: xml}, _scope) when is_binary(xml), do: xml

  defp document(invoice, scope), do: invoice |> InvoiceRenderer.render_fa3(scope: scope) |> IO.iodata_to_binary()

  defp offline?(%SalesInvoice{ksef_offline_xml: xml}), do: is_binary(xml)

  defp handle_submission_success({session_reference, invoice_reference}, sales_invoice_id, job) do
    schedule_verification(sales_invoice_id, session_reference, invoice_reference, job)

    Logger.info("Invoice submitted to KSeF",
      invoice_id: sales_invoice_id,
      operation: "submission"
    )
  end

  defp handle_submission_error(sales_invoice_id, {:exception, e, stacktrace}, job, scope, _error) do
    Logger.error("Exception during KSeF submission",
      invoice_id: sales_invoice_id,
      error_kind: ErrorKind.classify(e)
    )

    if final_attempt?(job) do
      withdraw_failed_submission(sales_invoice_id, e, job, scope)
      {:cancel, e}
    else
      unlock_for_retry(sales_invoice_id, e, job, scope)
      reraise e, stacktrace
    end
  end

  defp handle_submission_error(sales_invoice_id, reason, job, scope, error) do
    Logger.error("Failed to submit invoice",
      invoice_id: sales_invoice_id,
      error_kind: ErrorKind.classify(reason)
    )

    if final_attempt?(job) or SubmissionFailure.technical_correction_refused?(reason) do
      withdraw_failed_submission(sales_invoice_id, reason, job, scope)
      {:cancel, reason}
    else
      unlock_for_retry(sales_invoice_id, reason, job, scope)
      error
    end
  end

  defp load_invoice(sales_invoice_id, scope) do
    case SalesInvoice.by_id(sales_invoice_id, scope: scope, not_found_error?: false) do
      {:ok, nil} -> {:error, :invoice_not_found}
      {:ok, invoice} -> load_invoice_state(invoice)
      {:error, _error} = error -> error
    end
  end

  # A retry that finds the invoice marked by its own job was interrupted while sending it. It sends
  # again: had KSeF received the invoice, it reports a duplicate of itself.
  defp lock_invoice(invoice, job, scope) do
    case SalesInvoice.start_ksef_submission(
           invoice,
           %{sending_mark: sending_mark(job), retry?: job.attempt > 1},
           scope: scope
         ) do
      {:error, %Invalid{errors: [%StaleRecord{}]}} ->
        {:error, :invoice_already_submitted}

      # Read again, as it may have changed before this job held it, for example refused by KSeF.
      {:ok, %{id: id}} ->
        SalesInvoice.by_id(id,
          scope: scope,
          load: [sales_invoice_items: [:net_value, :vat_value, :gross_value]]
        )

      {:error, _error} = error ->
        error
    end
  end

  defp sending_mark(%Oban.Job{id: id}), do: "sending:#{id}"

  defp persist_session_reference(invoice, session_reference, scope) do
    opts = [scope: scope]

    updated_invoice =
      SalesInvoice.record_ksef_submission!(
        invoice,
        %{ksef_session_reference_number: session_reference},
        opts
      )

    {:ok, updated_invoice}
  end

  defp persist_invoice_reference(invoice, invoice_reference, scope) do
    opts = [scope: scope]

    updated_invoice =
      SalesInvoice.record_ksef_submission!(
        invoice,
        %{ksef_invoice_checksum: pending_invoice_reference(invoice_reference)},
        opts
      )

    {:ok, updated_invoice}
  end

  # The invoice is already sent, so verification goes on; the failure is still reported.
  defp close_session(access_token, session_reference, invoice) do
    case ApiClient.close_online_session(access_token, session_reference) do
      :ok ->
        :ok

      {:error, reason} ->
        FailureReporter.report(reason, :ksef_session_close, invoice.organization_id, invoice.id)
    end
  end

  # An invoice KSeF already took stays locked, and the retry goes on to verify it.
  defp unlock_for_retry(sales_invoice_id, reason, job, scope) do
    opts = [scope: scope]

    case SalesInvoice.by_id(sales_invoice_id, opts) do
      {:ok, %{ksef_number: nil} = invoice} ->
        if pending_verification_context(invoice) == :error and not is_nil(invoice.locked_at) and
             not in_another_sending?(invoice, job) do
          record_failure(invoice, reason, job, scope, will_retry: true)
          unlock_invoice(invoice, scope)
        end

      _ ->
        :ok
    end
  end

  # Whether the invoice is past the sending this job makes or verifies: withdrawn, or sent by another job.
  defp in_another_sending?(invoice, %Oban.Job{args: %{"action" => "verify"} = args}),
    do: pending_verification_context(invoice) != {:ok, args["session_reference"], args["invoice_reference"]}

  defp in_another_sending?(%{ksef_invoice_checksum: "sending:" <> _id = mark}, job), do: mark != sending_mark(job)

  defp in_another_sending?(_invoice, _job), do: false

  defp pending_verification_context(invoice) do
    with session_reference when is_binary(session_reference) <-
           invoice.ksef_session_reference_number,
         checksum when is_binary(checksum) <- invoice.ksef_invoice_checksum,
         "pending_ref:" <> invoice_reference <- checksum do
      {:ok, session_reference, invoice_reference}
    else
      _ -> :error
    end
  end

  defp pending_invoice_reference(invoice_reference) do
    "pending_ref:" <> invoice_reference
  end

  # A retried job of an attempt before the invoice was issued outside KSeF, where it stays.
  defp load_invoice_state(%SalesInvoice{ksef_exemption: exemption}) when not is_nil(exemption),
    do: {:error, :invoice_already_submitted}

  defp load_invoice_state(invoice) do
    case pending_verification_context(invoice) do
      {:ok, session_reference, invoice_reference} ->
        {:resume_verification, invoice, session_reference, invoice_reference}

      :error ->
        if is_nil(invoice.invoice_number),
          do: {:error, :invoice_is_draft},
          else: {:ok, invoice}
    end
  end

  # Unlocks invoice for editing/resubmission while preserving ksef_session_reference_number.
  # The session reference is kept as it represents the last used session - successful or failed.
  defp unlock_invoice(invoice, scope) do
    opts = [scope: scope]

    SalesInvoice.withdraw_ksef_submission!(invoice, opts)
  end

  defp schedule_verification(sales_invoice_id, session_reference, invoice_reference, %Oban.Job{args: args}) do
    %{
      "action" => "verify",
      "organization_id" => args["organization_id"],
      "sales_invoice_id" => sales_invoice_id,
      "session_reference" => session_reference,
      "invoice_reference" => invoice_reference,
      "resends" => Map.get(args, "resends", 0),
      "issued_by" => args["issued_by"]
    }
    |> new()
    |> Firmowid.Oban.insert!(skip_organization_id: true)
  end

  defp verify_invoice(
         %{
           "sales_invoice_id" => sales_invoice_id,
           "session_reference" => session_reference,
           "invoice_reference" => invoice_reference
         },
         %Oban.Job{} = job,
         scope
       ) do
    Logger.info("Verifying KSeF submission for sales invoice #{sales_invoice_id}")

    result =
      with :ok <- ensure_connected(scope.tenant),
           {:ok, access_token} <- SessionWorker.get_access_token(scope.tenant) do
        ApiClient.get_invoice_status(access_token, session_reference, invoice_reference)
      end

    # Read after KSeF answered: another verification may have withdrawn the invoice meanwhile.
    sales_invoice = SalesInvoice.by_id!(sales_invoice_id, scope: scope)

    if refusal?(result) and
         not awaiting_answer?(sales_invoice, result, {session_reference, invoice_reference}) do
      Logger.info("Ignoring KSeF's refusal of an earlier sending", invoice_id: sales_invoice_id)
      :ok
    else
      handle_verification_result(result, sales_invoice, job, scope)
    end
  end

  # The answers that withdraw the invoice or send it again.
  defp refusal?(:retry), do: true
  defp refusal?({:error, {:invoice_duplicate, _ksef_number, _session}}), do: true
  defp refusal?({:error, {:invoice_processing_failed, _code, _status}}), do: true
  defp refusal?(_result), do: false

  # An interrupted submission schedules its verification twice. Once the first one withdrew the
  # invoice, it may be issued and sent again, and a refusal of the old sending says nothing about it.
  # A duplicate that already gave the invoice its number goes on, to finish an interrupted confirmation.
  defp awaiting_answer?(%{ksef_number: number}, {:error, {:invoice_duplicate, number, _session}}, _sending)
       when is_binary(number), do: true

  defp awaiting_answer?(invoice, _result, {session_reference, invoice_reference}),
    do: pending_verification_context(invoice) == {:ok, session_reference, invoice_reference}

  # Without a usable credential no session can be renewed (a reconnecting one has no refresh token yet),
  # and a reauthentication job would only cancel.
  defp ensure_connected(organization_id) do
    actor = %SystemActor{org_id: organization_id, role: :ksef_session}

    case Credential.get_internal!(scope: %Scope{actor: actor, tenant: organization_id}) do
      %Credential{status: status} when status in [:working, :refreshing] -> :ok
      _no_usable_credential -> :disconnected
    end
  end

  defp handle_verification_result({:ok, %{ksef_number: ksef_number, invoice_hash: hash} = accepted}, invoice, job, scope) do
    opts = [scope: scope]

    SalesInvoice.confirm_in_ksef!(
      invoice,
      %{
        ksef_number: ksef_number,
        ksef_invoice_checksum: hash,
        ksef_session_reference_number: Map.get(accepted, :session_reference, job.args["session_reference"])
      },
      opts
    )

    record_attempt(invoice, %{outcome: :accepted}, job, scope)
    UpoWorker.enqueue!(invoice)

    Logger.info("Invoice received KSeF confirmation",
      invoice_id: invoice.id,
      operation: "verification"
    )

    Ksef.broadcast_ksef_status(scope.tenant, invoice.id, :submitted)
  end

  defp handle_verification_result(:pending, invoice, job, _scope) do
    # A snooze does not use up an attempt; Oban counts snoozes in the job's meta.
    snooze_count = Map.get(job.meta, "snoozed", 0)

    # KSeF has not rejected the invoice, so it stays numbered and locked and is checked hourly from then on.
    if snooze_count >= @max_verify_snooze_count do
      FailureReporter.report(:pending, :ksef_verification, invoice.organization_id, invoice.id)
      check_hourly(invoice, job)
    else
      Logger.debug("Invoice #{invoice.id} still pending, will retry")
      {:snooze, @verify_snooze_seconds}
    end
  end

  # The invoice stays locked and numbered until the organization reconnects to KSeF.
  defp handle_verification_result(:disconnected, invoice, job, _scope) do
    Logger.info("KSeF is disconnected; checking the invoice again later", invoice_id: invoice.id)
    check_hourly(invoice, job)
  end

  # KSeF cancelled the processing on its side and asks to send the invoice again.
  defp handle_verification_result(:retry, invoice, job, scope) do
    resends = Map.get(job.args, "resends", 0)

    if resends < @max_resends do
      Logger.warning("KSeF asked to resubmit the invoice; sending it again",
        invoice_id: invoice.id,
        operation: "verification"
      )

      result =
        Ash.transact(
          SalesInvoice,
          fn ->
            unlock_invoice(invoice, scope)

            invoice
            |> new_submission(
              %{
                "organization_id" => scope.tenant,
                "resends" => resends + 1,
                "issued_by" => job.args["issued_by"]
              },
              schedule_in: @resend_delay_seconds
            )
            |> Firmowid.Oban.insert!(skip_organization_id: true)
          end,
          tenant: scope.tenant
        )

      case result do
        {:ok, _job} ->
          record_failure(invoice, :retry, job, scope, will_retry: true)

        # Another verification of the same sending already sent the invoice again or withdrew it.
        {:error, %Invalid{errors: [%StaleRecord{}]}} ->
          Logger.info("The invoice is already in another sending to KSeF", invoice_id: invoice.id)
      end
    else
      # Cancelled like any final failure: without a record of the attempt, only the job's state
      # tells `SubmissionInfo` that a correction deleted here was ever sent.
      withdraw_failed_submission(invoice.id, :retry, job, scope)
      {:cancel, :retry}
    end
  end

  defp handle_verification_result({:error, {:invoice_duplicate, ksef_number, session} = reason}, invoice, job, scope) do
    case stored_invoice_hash(invoice, ksef_number, job, scope) do
      {:ok, hash} ->
        # KSeF accepted the invoice in the session of that earlier sending, and gives its UPO only there.
        handle_verification_result(
          {:ok, %{ksef_number: ksef_number, invoice_hash: hash, session_reference: session}},
          invoice,
          job,
          scope
        )

      :other_document ->
        Logger.warning("Invoice matched existing KSeF document; rejecting submission",
          invoice_id: invoice.id,
          operation: "verification"
        )

        withdraw_failed_submission(invoice.id, reason, job, scope)
        {:cancel, reason}

      {:error, _reason} = error ->
        handle_verification_result(error, invoice, job, scope)
    end
  end

  defp handle_verification_result({:error, {:invoice_processing_failed, _, _} = error}, invoice, job, scope) do
    fail_invoice(invoice, error, job, scope)
  end

  defp handle_verification_result({:error, reason} = error, invoice, job, _scope) do
    Logger.error("Failed to verify invoice",
      invoice_id: invoice.id,
      error_kind: ErrorKind.classify(reason)
    )

    # An unreadable status is not a rejection; keep the invoice locked and retry.
    if final_attempt?(job) do
      FailureReporter.report(reason, :ksef_verification, invoice.organization_id, invoice.id)
      check_hourly(invoice, job)
    else
      error
    end
  end

  # The verification is scheduled right after the sending, so its age is how long the invoice waits.
  defp check_hourly(invoice, %Oban.Job{args: args, inserted_at: sent_at}) do
    UnsentInvoiceEmailWorker.schedule_if_waiting_long(invoice, sent_at, args["issued_by"])
    {:snooze, @recheck_after_seconds}
  end

  # An invoice sent again after KSeF had accepted an earlier sending whose response was lost
  # (a timed-out request is retried) is rejected as a duplicate of itself. The document KSeF
  # stores is then this invoice, rendered at another moment, and its number is the invoice's.
  defp stored_invoice_hash(_invoice, nil, _job, _scope), do: :other_document

  defp stored_invoice_hash(invoice, ksef_number, job, scope) do
    with {:ok, access_token} <- SessionWorker.get_access_token(scope.tenant),
         {:ok, stored} <- ApiClient.get_invoice_xml(access_token, ksef_number) do
      rendered = document(invoice, scope)

      if without_creation_time(stored) == without_creation_time(rendered),
        do: {:ok, Ksef.compute_fa3_checksum(stored)},
        else: :other_document
    else
      # KSeF does not give the seller the document, so it is not this invoice. A document KSeF
      # has just numbered may not be readable yet, so only the last attempt concludes that.
      {:error, {:unexpected_response, status, _body}} = error when status in 400..499 ->
        if final_attempt?(job), do: :other_document, else: error

      {:error, _reason} = error ->
        error
    end
  end

  defp without_creation_time(xml), do: String.replace(xml, ~r|<DataWytworzeniaFa>[^<]*</DataWytworzeniaFa>|, "")

  defp fail_invoice(invoice, error, job, scope) do
    Logger.error("Invoice verification failed",
      invoice_id: invoice.id,
      error_kind: ErrorKind.classify(error)
    )

    withdraw_failed_submission(invoice.id, error, job, scope)
    {:cancel, error}
  end

  # Terminal failure: a numbered document must not stay outside KSeF.
  defp withdraw_failed_submission(sales_invoice_id, reason, job, scope) do
    result = SalesInvoice.by_id(sales_invoice_id, scope: scope, load: [:is_correction])

    with {:ok, %{ksef_number: nil} = invoice} <- result,
         true <- in_another_sending?(invoice, job) do
      Logger.info("Leaving alone an invoice in another sending to KSeF",
        invoice_id: sales_invoice_id
      )
    else
      _in_this_sending -> withdraw_failed_submission(result, sales_invoice_id, reason, job, scope)
    end
  end

  defp withdraw_failed_submission(result, sales_invoice_id, reason, job, scope) do
    FailureReporter.report(reason, :ksef_submission, scope.tenant, sales_invoice_id)

    # Before the invoice loses its number or, as a correction, is deleted.
    with {:ok, %{ksef_number: nil} = invoice} <- result,
         do: record_failure(invoice, reason, job, scope, will_retry: false)

    # All or nothing: a repeated verification leaves alone an invoice that no longer waits for KSeF,
    # so it would not finish a withdrawal interrupted halfway.
    # The tenant comes from the job, where it has no type: `Ash.transact/3` declares it a module, so
    # Dialyzer rejects `scope.tenant`, which it knows here to be a string.
    {:ok, :ok} =
      Ash.transact(SalesInvoice, fn -> withdraw(result, reason, job, scope) end, tenant: job.args["organization_id"])

    Ksef.broadcast_ksef_status(scope.tenant, sales_invoice_id, :failed)
    :ok
  end

  defp withdraw(result, reason, job, scope) do
    case result do
      # Issued in offline24 mode, so possibly already in the buyer's hands: it keeps its number.
      # A rejected document is remembered, so sending it again corrects it technically.
      {:ok, %{ksef_number: nil, ksef_offline_xml: xml} = invoice} when is_binary(xml) ->
        invoice =
          if rejected_by_ksef?(reason),
            do: SalesInvoice.record_offline_rejection!(invoice, scope: scope),
            else: invoice

        unlock_invoice(invoice, scope)

        Logger.info("Unlocked an offline24 invoice KSeF did not accept", invoice_id: invoice.id)

      {:ok, %{ksef_number: nil, is_correction: false} = invoice} ->
        SalesInvoice.return_to_draft!(invoice, scope: scope)

        Logger.info("Returned invoice KSeF did not accept to a draft", invoice_id: invoice.id)

      {:ok, %{ksef_number: nil, is_correction: true} = invoice} ->
        invoice
        |> unlock_invoice(scope)
        |> delete_failed_correction(scope)

      _accepted_or_missing ->
        :ok
    end

    with {:ok, %{ksef_number: nil} = invoice} <- result,
         do: UnsentInvoiceEmailWorker.schedule_after_failure(invoice, job.args["issued_by"])

    :ok
  end

  defp record_failure(invoice, reason, job, scope, will_retry: will_retry?) do
    attempt = reason |> SubmissionFailure.from_reason() |> Map.put(:will_retry, will_retry?)
    record_attempt(invoice, attempt, job, scope)
  end

  # The history only describes the exchange with KSeF: failing to write it is reported, but must
  # not keep an invoice from being confirmed, sent again or withdrawn.
  defp record_attempt(invoice, attempt, job, scope) do
    attempt =
      Map.merge(attempt, %{
        submitted_invoice_id: invoice.id,
        sales_invoice_id: invoice.id,
        corrected_invoice_id: invoice.corrected_invoice_id,
        invoice_number: invoice.invoice_number,
        buyer_name: InvoiceRenderer.buyer_name(invoice),
        session_reference: job.args["session_reference"] || invoice.ksef_session_reference_number,
        submitted_at: sent_at(job),
        finished_at: DateTime.utc_now()
      })

    case SalesInvoiceKsefSubmission.record(attempt, scope: scope) do
      {:ok, _attempt} ->
        :ok

      {:error, error} ->
        FailureReporter.report(error, :ksef_submission_record, scope.tenant, invoice.id)
    end
  end

  # A verification is scheduled right after its invoice was sent.
  defp sent_at(%Oban.Job{args: %{"action" => "verify"}, inserted_at: inserted_at}), do: inserted_at

  defp sent_at(%Oban.Job{attempted_at: attempted_at}), do: attempted_at

  # A technical correction mends only a technical rejection: not missing permissions (410, 415),
  # and not a duplicate, whose corrected document would carry the same number again.
  defp rejected_by_ksef?({:invoice_processing_failed, code, _status}), do: code not in [410, 415]
  defp rejected_by_ksef?(_reason), do: false

  defp delete_failed_correction(correction, scope) do
    case SalesInvoice.destroy(correction, scope: scope) do
      :ok ->
        Logger.info("Deleted correction KSeF did not accept", invoice_id: correction.id)

      {:error, reason} ->
        FailureReporter.report(reason, :ksef_submission, scope.tenant, correction.id)
    end
  end

  defp final_attempt?(%Oban.Job{attempt: attempt, max_attempts: max_attempts}) do
    attempt >= max_attempts
  end
end
