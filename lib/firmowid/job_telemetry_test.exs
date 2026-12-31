defmodule Firmowid.JobTelemetryTest do
  @moduledoc false
  use Firmowid.DataCase, async: false

  import Firmowid.SentryReports

  alias Firmowid.Ksef.Workers.FetchWorker
  alias Oban.Lifeline

  # Runs the real Lifeline: the report depends on what it tells about the jobs it discards.
  test "a job whose process died on its last attempt is reported, one that runs again is not" do
    receive_sentry_reports()
    organization_id = Ecto.UUID.generate()

    lost = insert_orphaned_job!(organization_id, 3)
    retried = insert_orphaned_job!(organization_id, 2)

    rescue_orphaned_jobs()

    assert Repo.reload!(lost, prefix: "oban").state == "discarded"
    assert Repo.reload!(retried, prefix: "oban").state == "available"

    lost_id = lost.id

    assert_received {:sentry_report,
                     %{
                       tags: %{
                         action: :lost_background_job,
                         error_kind: "process_died_on_last_attempt",
                         oban_worker: "Firmowid.Ksef.Workers.FetchWorker",
                         oban_job_id: ^lost_id,
                         organization_id: ^organization_id
                       },
                       exception: [%{stacktrace: %{frames: [%{module: FetchWorker}]}}]
                     }}

    refute_received {:sentry_report, _event}
  end

  defp insert_orphaned_job!(organization_id, attempt) do
    %{"action" => "initiate_export", "organization_id" => organization_id}
    |> FetchWorker.new()
    |> Ecto.Changeset.change(
      state: "executing",
      attempt: attempt,
      attempted_at: DateTime.shift(DateTime.utc_now(), hour: -1)
    )
    |> Repo.insert!(prefix: "oban")
  end

  # The application's own instance runs no plugins in tests.
  defp rescue_orphaned_jobs do
    name = make_ref()

    start_supervised!(
      {Oban,
       name: name,
       repo: Repo,
       prefix: "oban",
       notifier: Oban.Notifiers.Isolated,
       peer: Oban.Peers.Isolated,
       stager: false,
       plugins: [{Lifeline, rescue_after: to_timeout(minute: 30)}]}
    )

    lifeline = Oban.Registry.whereis(name, {:plugin, Lifeline})
    send(lifeline, :rescue)
    # Answers after the message above was handled.
    :sys.get_state(lifeline)
  end
end
