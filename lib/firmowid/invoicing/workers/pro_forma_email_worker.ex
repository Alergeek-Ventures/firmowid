defmodule Firmowid.Invoicing.Workers.ProFormaEmailWorker do
  @moduledoc """
  Sends one queued pro forma e-mail and records how it ended on the pro forma.

  As in `Firmowid.Invoicing.Workers.SalesInvoiceEmailWorker`, every attempt of a job sends the same
  Resend idempotency key, so a retry after the provider accepted the e-mail does not send it again.
  """

  use Oban.Worker,
    queue: :sales_invoice_emails,
    max_attempts: 2,
    unique: [keys: [:pro_forma_invoice_id], period: :infinity, states: :incomplete]

  alias Firmowid.ErrorKind
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.Services.ProFormaEmailSender
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Logger

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"organization_id" => organization_id, "pro_forma_invoice_id" => id}} = job) do
    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :sales_invoice_processor},
      tenant: organization_id
    }

    case ProFormaInvoice.by_id(id, scope: scope, not_found_error?: false) do
      # Deleted before the job ran.
      {:ok, nil} -> {:cancel, :pro_forma_not_found}
      {:ok, pro_forma} -> deliver(pro_forma, job, scope)
      {:error, error} -> {:error, error}
    end
  end

  defp deliver(pro_forma, job, scope) do
    case ProFormaEmailSender.deliver(pro_forma, "pro-forma-email-#{job.id}", scope) do
      {:ok, recipient} ->
        record(pro_forma, :sent, recipient, scope)
        :ok

      # Resend answers a retry this way when an earlier attempt of the job already sent the e-mail.
      {:error, recipient, {409, %{"name" => "invalid_idempotent_request"}}} when job.attempt > 1 ->
        record(pro_forma, :sent, recipient, scope)
        :ok

      {:error, recipient, reason} ->
        Logger.warning(
          "Pro forma email attempt failed pro_forma_id=#{pro_forma.id} attempt=#{job.attempt}/#{job.max_attempts} " <>
            "reason=#{ErrorKind.classify(reason)}"
        )

        if job.attempt >= job.max_attempts do
          record(pro_forma, :failed, recipient, scope)
          {:cancel, reason}
        else
          {:error, reason}
        end
    end
  end

  defp record(pro_forma, status, recipient, scope) do
    ProFormaInvoice.record_email!(
      pro_forma,
      %{email_status: status, emailed_to: recipient, emailed_at: DateTime.utc_now()},
      scope: scope
    )
  end
end
