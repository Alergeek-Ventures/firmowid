defmodule Firmowid.Repo.Migrations.SendAnalysisAnnouncementEmail do
  @moduledoc """
  Emails every organization's members who can open the Analysis the email that introduces it,
  through `Firmowid.Analysis.Workers.AnnouncementEmailWorker`, once. The jobs wait five minutes,
  so that only the deployed release runs them.
  """

  use Ecto.Migration

  def up do
    execute("""
    INSERT INTO oban.oban_jobs (state, queue, worker, args, max_attempts, scheduled_at)
    SELECT 'scheduled', 'notification_emails', 'Firmowid.Analysis.Workers.AnnouncementEmailWorker',
      jsonb_build_object('organization_id', id), 3, now() + interval '5 minutes'
    FROM organizations
    WHERE analysis_email_sent_at IS NULL
    """)
  end

  def down, do: :ok
end
