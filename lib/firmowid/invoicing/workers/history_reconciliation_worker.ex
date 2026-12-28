defmodule Firmowid.Invoicing.Workers.HistoryReconciliationWorker do
  @moduledoc """
  Links or skips an organization's invoices from a KSeF history import
  (`Firmowid.Invoicing.HistoryReconciliation`), in batches between which other matching runs.

  An import queues it a while after its first historical invoice, so it settles the whole package;
  one job per organization waits at a time.

  It has one attempt. While an invoice still awaits, the hourly `MatchingWorker` queues it again,
  also after a deploy cut it off, and what fails, such as a missing exchange rate, takes hours to
  change. The next batch (`{:snooze, 1}`) does not count as an attempt.
  """

  use Oban.Worker,
    queue: :invoicing,
    max_attempts: 1,
    unique: [
      period: :infinity,
      keys: [:organization_id],
      states: [:available, :scheduled, :retryable]
    ]

  alias Firmowid.Invoicing.HistoryReconciliation

  @batch 20
  @delay_seconds 600

  @doc "Queues the reconciliation of the organization's historical invoices in ten minutes."
  @spec enqueue(Ash.UUID.t()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue(organization_id) do
    %{organization_id: organization_id}
    |> new(schedule_in: @delay_seconds)
    |> Firmowid.Oban.insert(skip_organization_id: true)
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"organization_id" => organization_id}}) do
    case HistoryReconciliation.reconcile(organization_id, @batch) do
      :done -> :ok
      :more -> {:snooze, 1}
      {:error, error} -> {:error, error}
    end
  end
end
