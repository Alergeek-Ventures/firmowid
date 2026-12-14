defmodule Firmowid.Repo.Migrations.BackfillKsefCostInvoiceSaleDate do
  @moduledoc """
  Enqueues a one-off job that re-derives the sale date of KSeF cost invoices imported before the
  parser read it from the whole document. Ash cannot express this backfill: the value comes from
  the invoice XML in S3, so the job reads it, not the migration. The job waits five minutes, so
  that only the deployed release runs it. A database without such invoices (tests, a fresh
  development setup) gets no job.
  """

  use Ecto.Migration

  def up do
    execute("""
    INSERT INTO oban.oban_jobs (state, queue, worker, args, max_attempts, scheduled_at)
    SELECT 'scheduled', 'cost_invoices', 'Firmowid.Ksef.Workers.BackfillCostInvoiceSaleDateWorker',
      '{}', 3, now() + interval '5 minutes'
    WHERE EXISTS (
      SELECT 1 FROM cost_invoices
      WHERE ksef_number IS NOT NULL AND blob_id IS NOT NULL AND sale_date = issue_date
    )
    """)
  end

  def down, do: :ok
end
