defmodule Firmowid.Repo.Migrations.RequeueKsefCostInvoiceSwiftBackfill do
  @moduledoc """
  Enqueues the SWIFT backfill of KSeF cost invoices once more. Its first job stopped at an invoice
  whose XML S3 no longer holds and was discarded; the worker now skips such a document. The job
  fills only invoices still without a SWIFT code. A database without such invoices (tests, a fresh
  development setup) gets no job.
  """

  use Ecto.Migration

  def up do
    execute("""
    INSERT INTO oban.oban_jobs (queue, worker, args, max_attempts)
    SELECT 'cost_invoices', 'Firmowid.Ksef.Workers.BackfillCostInvoiceSwiftWorker', '{}', 3
    WHERE EXISTS (
      SELECT 1 FROM cost_invoices
      WHERE ksef_number IS NOT NULL
        AND blob_id IS NOT NULL
        AND account_number IS NOT NULL
        AND account_swift IS NULL
    )
    """)
  end

  def down, do: :ok
end
