defmodule Firmowid.Repo.Migrations.BackfillMisreadCostInvoiceIdentifiers do
  @moduledoc """
  Enqueues a one-off job that checks the seller's account and NIP of cost invoices read from
  documents before the reading verified them, and reads a misread value again. Ash cannot
  express this backfill: the second reading needs the file in S3 and OpenAI, so the job does
  it, not the migration. The job waits five minutes, so that only the deployed release runs it.
  A database without such invoices (tests, a fresh development setup) gets no job.
  """

  use Ecto.Migration

  def up do
    execute("""
    INSERT INTO oban.oban_jobs (state, queue, worker, args, max_attempts, scheduled_at)
    SELECT 'scheduled', 'cost_invoices', 'Firmowid.Invoicing.Workers.BackfillMisreadCostInvoiceIdentifiersWorker',
      '{}', 3, now() + interval '5 minutes'
    WHERE EXISTS (
      SELECT 1 FROM cost_invoices
      WHERE ksef_number IS NULL
        AND ksef_downloaded_at IS NULL
        AND ksef_permanent_storage_date IS NULL
        AND blob_id IS NOT NULL
        AND (account_number IS NOT NULL OR seller_nip IS NOT NULL)
    )
    """)
  end

  def down, do: :ok
end
