defmodule Firmowid.Ksef.SubmissionInfo do
  @moduledoc """
  Struct representing the KSeF submission status for a sales invoice.

  Encapsulates all information about an invoice's KSeF submission lifecycle,
  including timestamps, identifiers, and error details. `for_invoice/1` and
  `for_invoices/1` derive it from the invoice, its latest `SubmissionWorker` job, which tells
  whether it is being sent, and the recorded outcome of its last attempt
  (`Firmowid.Invoicing.SalesInvoiceKsefSubmission`), which also tells why it failed. A finished job
  counts only until it is pruned, for an attempt that ended without a record.

  ## Statuses

  - `:not_submitted` - Invoice has never been submitted to KSeF
  - `:submitting` - Submission is in progress (job pending/executing)
  - `:submitted` - Successfully confirmed by KSeF (has ksef_number)
  - `:failed` - Submission was attempted but failed

  ## Examples

      # Not submitted
      %SubmissionInfo{status: :not_submitted}

      # Successfully submitted
      %SubmissionInfo{
        status: :submitted,
        ksef_number: "1234567890-20260128-ABC123",
        session_reference: "20260128-SO-...",
        submitted_at: ~U[2026-01-28 21:54:04Z],
        confirmed_at: ~U[2026-01-28 21:54:10Z]
      }

      # Failed submission
      %SubmissionInfo{
        status: :failed,
        session_reference: "20260128-SO-...",
        submitted_at: ~U[2026-01-28 21:54:04Z],
        failed_at: ~U[2026-01-28 21:54:05Z],
        error: "Błąd walidacji KSeF: nieprawidłowy kod kraju"
      }
  """

  use Gettext, backend: Firmowid.Gettext

  import Ecto.Query

  alias Firmowid.Invoicing.SalesInvoiceKsefSubmission
  alias Firmowid.Ksef.SubmissionFailure
  alias Firmowid.Repo

  @unfinished_states ["available", "scheduled", "executing", "retryable"]

  @type status :: :not_submitted | :submitting | :submitted | :failed

  @type t :: %__MODULE__{
          status: status(),
          submitted_at: DateTime.t() | nil,
          confirmed_at: DateTime.t() | nil,
          failed_at: DateTime.t() | nil,
          ksef_number: String.t() | nil,
          session_reference: String.t() | nil,
          error: String.t() | nil
        }

  defstruct [
    :status,
    :submitted_at,
    :confirmed_at,
    :failed_at,
    :ksef_number,
    :session_reference,
    :error
  ]

  @doc "Returns `true` if the invoice was successfully submitted to KSeF."
  @spec submitted?(t()) :: boolean()
  def submitted?(%__MODULE__{status: :submitted}), do: true
  def submitted?(%__MODULE__{}), do: false

  @doc "Returns `true` if the submission is currently in progress."
  @spec submitting?(t()) :: boolean()
  def submitting?(%__MODULE__{status: :submitting}), do: true
  def submitting?(%__MODULE__{}), do: false

  @doc """
  Returns whether normal invoice editing must be blocked: the invoice is on its way to KSeF. One
  issued outside KSeF is locked for good, but waits for nothing.
  """
  @spec editing_blocked?(map(), t()) :: boolean()
  def editing_blocked?(%{ksef_number: nil, ksef_exemption: nil, locked_at: locked_at}, _submission_info)
      when not is_nil(locked_at), do: true

  def editing_blocked?(_invoice, submission_info), do: submitting?(submission_info)

  # A correction from before KSeF was mandatory. It has no lock, which orders the corrections of an
  # invoice (see `SalesInvoiceChain`), so another one could not follow it.
  defp correction_before_ksef?(
         %{ksef_number: nil, ksef_exemption: nil, corrected_invoice_id: corrected_id} = invoice,
         submission_info
       )
       when not is_nil(corrected_id), do: not offline?(invoice) and not editing_blocked?(invoice, submission_info)

  defp correction_before_ksef?(_invoice, _submission_info), do: false

  @doc """
  Returns whether the invoice was issued in offline24 mode and KSeF has not numbered it yet.
  """
  @spec awaiting_ksef?(map()) :: boolean()
  def awaiting_ksef?(%{ksef_number: nil} = invoice), do: offline?(invoice)
  def awaiting_ksef?(_invoice), do: false

  defp offline?(invoice), do: is_binary(Map.get(invoice, :ksef_offline_xml))

  @doc "Returns whether the edit control is unavailable; `edit_unavailable_reason/2` explains why."
  @spec edit_unavailable?(map(), t()) :: boolean()
  def edit_unavailable?(invoice, submission_info) do
    editing_blocked?(invoice, submission_info) or awaiting_ksef?(invoice) or
      correction_before_ksef?(invoice, submission_info)
  end

  @doc "Explains why an invoice corrected before KSeF was mandatory cannot be corrected again."
  @spec correction_before_ksef_message() :: String.t()
  def correction_before_ksef_message,
    do:
      gettext(
        "This invoice was already corrected before KSeF was mandatory. Issue its next correction in the taxpayer's application (Aplikacja Podatnika KSeF)."
      )

  @doc "Explains why the edit control is unavailable, for an invoice that is locked, corrected before KSeF or issued offline."
  @spec edit_unavailable_reason(map(), t()) :: String.t()
  def edit_unavailable_reason(invoice, submission_info) do
    cond do
      correction_before_ksef?(invoice, submission_info) ->
        correction_before_ksef_message()

      awaiting_ksef?(invoice) ->
        awaiting_ksef_message()

      true ->
        gettext("The invoice is locked. Editing will be available once the submission to KSeF is finished.")
    end
  end

  @doc "Explains why an invoice issued offline cannot be edited before KSeF has it."
  @spec awaiting_ksef_message() :: String.t()
  def awaiting_ksef_message, do: gettext("The invoice was issued offline. You can correct it once KSeF receives it.")

  @doc "Returns `true` if the submission failed."
  @spec failed?(t()) :: boolean()
  def failed?(%__MODULE__{status: :failed}), do: true
  def failed?(%__MODULE__{}), do: false

  @doc "Returns `true` if submission has been attempted (submitted, submitting, or failed)."
  @spec attempted?(t()) :: boolean()
  def attempted?(%__MODULE__{status: :not_submitted}), do: false
  def attempted?(%__MODULE__{}), do: true

  @doc """
  Returns the submission information of a sales invoice. Takes any map with the
  invoice's `id`, `ksef_number`, `ksef_exemption`, `ksef_session_reference_number` and `locked_at`.
  """
  @spec for_invoice(map()) :: t()
  def for_invoice(invoice) do
    [submission_info] = for_invoices([invoice])
    submission_info
  end

  @doc """
  Returns submission information in invoice order, fetching the latest submission
  job and the last recorded outcome of every invoice in one query each.
  """
  @spec for_invoices([map()]) :: [t()]
  def for_invoices([]), do: []

  def for_invoices(invoices) do
    ids = Enum.map(invoices, & &1.id)
    jobs = get_latest_submission_jobs(ids)
    outcomes = get_last_outcomes(ids)

    Enum.map(invoices, fn invoice ->
      job = Map.get(jobs, to_string(invoice.id))
      outcome = Map.get(outcomes, invoice.id)

      cond do
        # Issued outside KSeF after KSeF rejected its draft: the attempt no longer concerns it.
        Map.get(invoice, :ksef_exemption) -> %__MODULE__{status: :not_submitted}
        outcome && not sent_since?(job, outcome) -> recorded_info(invoice, outcome, job)
        true -> submission_info(invoice, job)
      end
    end)
  end

  # A job added after the recorded attempt ended sends the invoice again and tells how that goes.
  # One added before may check the same session once more, which updates the record.
  defp sent_since?(nil, _outcome), do: false

  defp sent_since?(job, outcome), do: DateTime.after?(get_job_timestamp(job, :inserted_at), outcome.finished_at)

  defp recorded_info(%{ksef_number: ksef_number}, %{outcome: :accepted} = attempt, _job) when not is_nil(ksef_number) do
    %__MODULE__{
      status: :submitted,
      ksef_number: ksef_number,
      session_reference: attempt.session_reference,
      submitted_at: attempt.submitted_at,
      confirmed_at: attempt.finished_at
    }
  end

  # The invoice's KSeF number decides whether KSeF has it, and the record only adds to it.
  defp recorded_info(invoice, %{outcome: outcome} = attempt, job) do
    if outcome == :accepted or Map.get(invoice, :ksef_number) do
      submission_info(invoice, job)
    else
      %__MODULE__{
        status: :failed,
        session_reference: attempt.session_reference,
        submitted_at: attempt.submitted_at,
        failed_at: attempt.finished_at,
        error: SubmissionFailure.message(attempt)
      }
    end
  end

  defp submission_info(%{ksef_number: ksef_number} = invoice, job) when not is_nil(ksef_number) do
    # Successfully submitted - has KSeF number
    %__MODULE__{
      status: :submitted,
      ksef_number: ksef_number,
      session_reference: invoice.ksef_session_reference_number,
      submitted_at: get_job_timestamp(job, :inserted_at),
      confirmed_at: get_job_timestamp(job, :completed_at) || invoice.locked_at
    }
  end

  defp submission_info(%{id: _id} = invoice, job) do
    ref = Map.get(invoice, :ksef_session_reference_number)

    case job_status(job) do
      :failed ->
        %__MODULE__{
          status: :failed,
          session_reference: ref,
          submitted_at: get_job_timestamp(job, :inserted_at),
          failed_at: get_job_timestamp(job, :cancelled_at) || get_job_timestamp(job, :discarded_at),
          error: gettext("An unexpected error occurred while sending to KSeF")
        }

      :pending ->
        %__MODULE__{
          status: :submitting,
          session_reference: ref,
          submitted_at: get_job_timestamp(job, :inserted_at)
        }

      :completed when not is_nil(ref) ->
        # Job completed but no ksef_number - unusual state, treat as failed
        %__MODULE__{
          status: :failed,
          session_reference: ref,
          submitted_at: get_job_timestamp(job, :inserted_at),
          failed_at: get_job_timestamp(job, :completed_at),
          error: gettext("Submission finished without confirmation from KSeF")
        }

      :completed ->
        %__MODULE__{status: :not_submitted}

      nil when not is_nil(ref) ->
        # No job found but has session reference - treat as failed
        %__MODULE__{
          status: :failed,
          session_reference: ref,
          error: gettext("No submission information")
        }

      nil ->
        %__MODULE__{status: :not_submitted}
    end
  end

  # The callers read the invoices as the user, and some hold only an id, without the tenant an
  # Ash read needs: like the jobs below, the outcomes are fetched by the ids of those invoices,
  # also of a correction deleted after KSeF refused it.
  defp get_last_outcomes(sales_invoice_ids) do
    SalesInvoiceKsefSubmission
    |> where([s], s.submitted_invoice_id in ^sales_invoice_ids and not s.will_retry)
    |> distinct([s], s.submitted_invoice_id)
    |> order_by([s], desc: s.submitted_at)
    |> Repo.all()
    |> Map.new(&{&1.submitted_invoice_id, &1})
  end

  # An unfinished job goes before a newer finished one: when two jobs send one invoice, the one that
  # lost is cancelled, and the other still sends it.
  # Oban.Job is not an Ash resource — raw Ecto query is required here.
  defp get_latest_submission_jobs(sales_invoice_ids) do
    sales_invoice_ids = Enum.map(sales_invoice_ids, &to_string/1)

    Oban.Job
    |> where(
      [j],
      j.worker == "Firmowid.Ksef.Workers.SubmissionWorker" and
        fragment("?->>'sales_invoice_id'", j.args) in ^sales_invoice_ids
    )
    |> distinct([j], fragment("?->>'sales_invoice_id'", j.args))
    |> order_by([j], desc: j.state in ^@unfinished_states, desc: j.inserted_at)
    |> Repo.all(oban_jobs: true)
    |> Map.new(fn job -> {job.args["sales_invoice_id"], job} end)
  end

  defp job_status(nil), do: nil

  defp job_status(%Oban.Job{state: state}) when state in ["discarded", "cancelled"], do: :failed

  defp job_status(%Oban.Job{state: state}) when state in @unfinished_states, do: :pending

  defp job_status(%Oban.Job{state: "completed"}), do: :completed
  defp job_status(%Oban.Job{}), do: nil

  defp get_job_timestamp(nil, _field), do: nil

  defp get_job_timestamp(%Oban.Job{} = job, field) do
    case Map.get(job, field) do
      %NaiveDateTime{} = dt -> DateTime.from_naive!(dt, "Etc/UTC")
      %DateTime{} = dt -> dt
      nil -> nil
    end
  end
end
