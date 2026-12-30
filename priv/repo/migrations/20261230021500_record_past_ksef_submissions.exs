defmodule Firmowid.Repo.Migrations.RecordPastKsefSubmissions do
  @moduledoc """
  Records the attempts to send invoices to KSeF that ended before
  `Firmowid.Invoicing.SalesInvoiceKsefSubmission` existed. Only their jobs tell how they ended, and
  those can be pruned once this has run.

  One attempt is recorded per job that ended it, with the times `Firmowid.Ksef.SubmissionInfo` reads
  from that job: a finished verification of the session that gave the invoice its KSeF number, or a
  cancelled or discarded job. The old failures in production are of two kinds: KSeF refused the
  document, which the error tells with its code, description and details, or the invoice was never
  sent, which is recorded without a reason, as the worker does. An attempt the worker has recorded
  itself is left out, so running this again adds nothing.

  An attempt of an invoice deleted since then has only its `submitted_invoice_id`. One that is not the
  invoice's last session has no number, because the invoice may have been given another one since.

  Ash generates only the changes of the schema, so this is written by hand.
  """

  use Ecto.Migration

  def up do
    execute("""
    UPDATE sales_invoice_ksef_submissions
    SET submitted_invoice_id = sales_invoice_id
    WHERE submitted_invoice_id IS NULL
    """)

    execute("""
    INSERT INTO sales_invoice_ksef_submissions (
      submitted_invoice_id, sales_invoice_id, corrected_invoice_id, organization_id, invoice_number,
      session_reference, submitted_at, finished_at, outcome, error_code, error_description,
      error_details
    )
    SELECT
      attempt.invoice_id, invoice.id, invoice.corrected_invoice_id, organization.id,
      CASE
        WHEN invoice.ksef_session_reference_number = attempt.session_reference
        THEN invoice.invoice_number
      END,
      attempt.session_reference, attempt.submitted_at, attempt.finished_at,
      CASE
        WHEN attempt.state = 'completed' THEN 'accepted'
        WHEN refusal.code IS NOT NULL THEN 'rejected'
        ELSE 'failed'
      END,
      refusal.code::bigint, refusal.description,
      ARRAY(SELECT detail[1] FROM regexp_matches(refusal.details, '"([^"]+)"', 'g') AS detail)
    FROM (
      SELECT
        state::text AS state,
        args->>'action' AS action,
        (args->>'sales_invoice_id')::uuid AS invoice_id,
        (args->>'organization_id')::uuid AS organization_id,
        args->>'session_reference' AS session_reference,
        inserted_at AS submitted_at,
        coalesce(completed_at, cancelled_at, discarded_at) AS finished_at,
        errors[array_upper(errors, 1)]->>'error' AS error
      FROM oban.oban_jobs
      WHERE worker = 'Firmowid.Ksef.Workers.SubmissionWorker'
        AND state IN ('completed', 'cancelled', 'discarded')
    ) AS attempt
    JOIN organizations AS organization ON organization.id = attempt.organization_id
    LEFT JOIN sales_invoices AS invoice ON invoice.id = attempt.invoice_id
    CROSS JOIN LATERAL (
      SELECT
        substring(attempt.error FROM 'invoice_processing_failed, ([0-9]+)') AS code,
        substring(attempt.error FROM '"description" => "([^"]*)"') AS description,
        substring(attempt.error FROM '"details" => \\[([^]]*)\\]') AS details
    ) AS refusal
    WHERE (
        attempt.state <> 'completed'
        OR (
          attempt.action = 'verify'
          AND invoice.ksef_number IS NOT NULL
          AND invoice.ksef_session_reference_number = attempt.session_reference
        )
      )
      AND NOT EXISTS (
        SELECT 1
        FROM sales_invoice_ksef_submissions AS recorded
        WHERE recorded.submitted_invoice_id = attempt.invoice_id
          AND NOT recorded.will_retry
          AND recorded.submitted_at BETWEEN attempt.submitted_at AND attempt.finished_at
      )
    ON CONFLICT (sales_invoice_id, session_reference) DO NOTHING
    """)
  end

  # The recorded attempts are true either way.
  def down, do: :ok
end
