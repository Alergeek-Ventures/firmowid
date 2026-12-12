defmodule Firmowid.Repo.Migrations.ImportKsefHistory do
  @moduledoc """
  Imports the KSeF history since 2026-02-01 of every organization connected to KSeF before a fetch
  reached back that far, through `Firmowid.Ksef.Workers.HistoryImportWorker`. Invoices already
  imported are passed over, and those issued more than two months before are settled by
  `Firmowid.Invoicing.HistoryReconciliation`. The jobs wait five minutes, so that only the deployed
  release, which knows the worker, runs them. A database without KSeF credentials (tests, a fresh
  development setup) gets no job.
  """

  use Ecto.Migration

  def up do
    execute("""
    INSERT INTO oban.oban_jobs (state, queue, worker, args, max_attempts, scheduled_at)
    SELECT 'scheduled', 'ksef_fetch', 'Firmowid.Ksef.Workers.HistoryImportWorker',
      jsonb_build_object('organization_id', organization_id), 3, now() + interval '5 minutes'
    FROM ksef_credentials
    """)
  end

  def down, do: :ok
end
