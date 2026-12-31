defmodule Firmowid.Repo.Migrations.FetchPastUpos do
  @moduledoc """
  Keeps the UPO of every sales invoice sent to KSeF from Firmowid before
  `Firmowid.Ksef.Workers.UpoWorker` did so on acceptance. The jobs wait five minutes, so that only
  the deployed release, which knows the worker, runs them, and then start one a second, because KSeF
  allows 120 of these requests a minute.
  """

  use Ecto.Migration

  def up do
    execute("""
    INSERT INTO oban.oban_jobs (state, queue, worker, args, max_attempts, scheduled_at)
    SELECT 'scheduled', 'ksef_fetch', 'Firmowid.Ksef.Workers.UpoWorker',
      jsonb_build_object('organization_id', organization_id, 'sales_invoice_id', id), 5,
      now() + interval '5 minutes' + row_number() OVER (ORDER BY id) * interval '1 second'
    FROM sales_invoices
    WHERE ksef_number IS NOT NULL AND ksef_session_reference_number IS NOT NULL
    """)
  end

  def down, do: :ok
end
