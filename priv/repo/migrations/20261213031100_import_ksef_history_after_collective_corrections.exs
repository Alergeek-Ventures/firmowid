defmodule Firmowid.Repo.Migrations.ImportKsefHistoryAfterCollectiveCorrections do
  @moduledoc """
  Runs the KSeF history import of every organization connected to KSeF once more, through
  `Firmowid.Ksef.Workers.HistoryImportWorker`, so that the collective corrections whose saving
  failed are fetched again; invoices already imported are passed over. The jobs wait five minutes,
  so that only the deployed release runs them.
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
