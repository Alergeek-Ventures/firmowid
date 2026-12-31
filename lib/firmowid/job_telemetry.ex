defmodule Firmowid.JobTelemetry do
  @moduledoc """
  Logs background job attempts with allowlisted organization and operation context, and reports
  to Sentry the jobs lost with their process.

  Oban's Sentry integration reports a failed attempt from the process that ran it. When that
  process dies with its container, `Oban.Lifeline` later finds the job still executing:
  it runs the job again, or discards it when that was the last attempt. Only a discarded job is
  lost, so only that one is reported; running again after a restart is part of every deploy.
  """

  import Ecto.Query, only: [from: 2]

  alias Firmowid.Degradation
  alias Firmowid.Repo
  alias Oban.Lifeline

  require Logger

  @events [
    [:oban, :job, :start],
    [:oban, :job, :stop],
    [:oban, :job, :exception],
    [:oban, :plugin, :stop]
  ]

  @doc "Attaches the background job handler once at application startup."
  @spec attach() :: :ok | {:error, :already_exists}
  def attach, do: :telemetry.attach_many(__MODULE__, @events, &__MODULE__.handle_event/4, nil)

  @doc "Adds safe job context to worker logs, records the outcome of each attempt and reports lost jobs."
  @spec handle_event([atom()], map(), map(), nil) :: :ok
  def handle_event([:oban, :job, :start], _measurements, %{job: job}, nil) do
    Logger.metadata(Map.to_list(context(job)))
    Logger.info("Background job started", oban_state: :executing)
  end

  def handle_event([:oban, :job, event], %{duration: duration}, %{job: job, state: state}, nil)
      when event in [:stop, :exception] do
    metadata =
      job
      |> context()
      |> Map.merge(%{
        oban_state: state,
        duration_ms: System.convert_time_unit(duration, :native, :millisecond)
      })
      |> Map.to_list()

    level = if event == :exception, do: :warning, else: :info
    Logger.log(level, "Background job finished", metadata)
  end

  def handle_event([:oban, :plugin, :stop], _measurements, %{plugin: Lifeline, discarded_jobs: [_ | _] = jobs}, nil) do
    # Lifeline names only the id, queue and state of a job.
    ids = Enum.map(jobs, & &1.id)

    lost_jobs = Repo.all(from(job in Oban.Job, where: job.id in ^ids), oban_jobs: true)

    Enum.each(lost_jobs, &report_lost_job/1)
  rescue
    # Telemetry detaches a handler that raises, and the next lost job would go unnoticed.
    error -> Degradation.report(error, :lost_background_job)
  catch
    :exit, reason -> Degradation.report(reason, :lost_background_job)
  end

  def handle_event([:oban, :plugin, :stop], _measurements, _metadata, nil), do: :ok

  # All of these come from this one place, so the worker stands in for the stacktrace: each
  # worker gets its own issue, as it does for a failed attempt.
  defp report_lost_job(job) do
    stacktrace =
      case Oban.Worker.from_string(job.worker) do
        {:ok, worker} -> [{worker, :perform, 1, []}]
        {:error, _unknown_worker} -> []
      end

    Degradation.report(:process_died_on_last_attempt, :lost_background_job,
      tags: job |> context() |> Map.put(:oban_state, job.state),
      stacktrace: stacktrace
    )
  end

  @doc "Builds safe context for lifecycle logs and the existing Sentry Oban error integration."
  @spec context(Oban.Job.t()) :: map()
  def context(job) do
    Map.reject(
      %{
        organization_id: job.args["organization_id"] || job.args["tenant"] || job.meta["organization_id"],
        oban_job_id: job.id,
        oban_worker: job.worker,
        oban_queue: job.queue,
        oban_attempt: job.attempt,
        oban_max_attempts: job.max_attempts,
        stage: job.args["action"],
        subject_type: subject_type(job)
      },
      fn {_key, value} -> is_nil(value) end
    )
  end

  defp subject_type(%{worker: "Firmowid.Ksef.Workers.FetchWorker", args: args}),
    do: Map.get(args, "subject_type", "Subject2")

  defp subject_type(_job), do: nil
end
