defmodule Firmowid.Repo.Migrations.BackfillKsefCostInvoiceSplitPayment do
  @moduledoc """
  Queues `Firmowid.Ksef.Workers.BackfillCostInvoiceSplitPaymentWorker`, which reads whether KSeF cost
  invoices imported so far require split payment. The job waits five minutes, so that only the
  deployed release, which knows the worker, runs it. A database without such invoices gets no job.
  """

  use Ecto.Migration

  def up do
    execute("""
    INSERT INTO oban.oban_jobs (state, queue, worker, args, max_attempts, scheduled_at)
    SELECT 'scheduled', 'cost_invoices', 'Firmowid.Ksef.Workers.BackfillCostInvoiceSplitPaymentWorker',
      '{}', 3, now() + interval '5 minutes'
    WHERE EXISTS (SELECT 1 FROM cost_invoices WHERE ksef_number IS NOT NULL)
    """)
  end

  def down, do: :ok
end
