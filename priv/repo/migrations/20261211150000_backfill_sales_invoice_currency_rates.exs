defmodule Firmowid.Repo.Migrations.BackfillSalesInvoiceCurrencyRates do
  @moduledoc """
  Enqueues a one-off job that fills the exchange rates of foreign-currency sales invoices saved
  before invoices kept them. Ash cannot express this backfill: the rates come from the NBP API, so
  the job reads them, not the migration. A database without such invoices (tests, a fresh
  development setup) gets no job.
  """

  use Ecto.Migration

  def up do
    execute("""
    INSERT INTO oban.oban_jobs (queue, worker, args, max_attempts)
    SELECT 'default', 'Firmowid.Invoicing.Workers.BackfillSalesInvoiceCurrencyRatesWorker', '{}', 3
    WHERE EXISTS (
      SELECT 1 FROM sales_invoices
      WHERE currency <> 'PLN' AND currency_rate_source IS NULL AND issue_date IS NOT NULL
    )
    """)
  end

  def down, do: :ok
end
