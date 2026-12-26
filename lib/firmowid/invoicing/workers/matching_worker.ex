defmodule Firmowid.Invoicing.Workers.MatchingWorker do
  @moduledoc """
  Oban worker that matches transactions with invoices and salaries.

  Handles three kinds of jobs:

    * `"matching"` (cron) — enqueues one job of each kind below per organization,
    * `"match_organization"` — matches all pending cost and sales invoices of one
      organization,
    * `"match_salaries"` — links the certain salaries of one organization. A job of its own,
      because one that waits for a retry keeps the next hourly one out: a failure with salaries
      must not hold up the invoices.

  Matching after a new cost invoice or a bank sync runs in the listeners of
  `Firmowid.Invoicing.Signals.cost_invoice_created` and
  `Firmowid.Finances.Signals.bank_account_synced`.
  """

  use Oban.Worker, queue: :invoicing

  alias Firmowid.Core.Organization
  alias Firmowid.Finances
  alias Firmowid.Invoicing.HistoryReconciliation
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Workers.HistoryReconciliationWorker
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Logger

  # Only one job of a kind per organization waits in the queue at a time, so a slow
  # run does not pile up hourly cron jobs.
  defp organization_job(name, organization_id) do
    new(%{name: name, organization_id: organization_id},
      unique: [
        period: :infinity,
        keys: [:name, :organization_id],
        states: [:available, :scheduled, :retryable]
      ]
    )
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"name" => "matching"}}) do
    # cross_tenant_reader: enumerate organization ids only; matching itself
    # runs per organization under a tenant-bound invoice_matcher actor.
    organization_ids =
      Organization
      |> Ash.Query.select([:id])
      |> Ash.read!(
        scope: %Scope{
          actor: %SystemActor{org_id: nil, role: :cross_tenant_reader},
          tenant: nil
        }
      )
      |> Enum.map(& &1.id)

    Logger.info("Dispatching invoice matching for #{length(organization_ids)} organizations")

    for organization_id <- organization_ids, name <- ["match_organization", "match_salaries"] do
      name
      |> organization_job(organization_id)
      |> Firmowid.Oban.insert!(skip_organization_id: true)
    end

    :ok
  end

  def perform(%Oban.Job{args: %{"name" => "match_organization", "organization_id" => organization_id}}) do
    Logger.info("Matching invoices for organization #{organization_id}")

    scope = InvoiceMatching.matcher_scope(organization_id)

    # An import committed as the reconciliation finished leaves its invoices to this hourly pass.
    if HistoryReconciliation.awaiting?(scope),
      do: {:ok, _job} = HistoryReconciliationWorker.enqueue(organization_id)

    InvoiceMatching.match_cost_invoices(scope)
    InvoiceMatching.match_sales_invoices(scope)
  end

  # Also hourly, not only after a bank sync, as hours may be submitted after the transfer.
  def perform(%Oban.Job{args: %{"name" => "match_salaries", "organization_id" => organization_id}}) do
    Finances.match_transaction_salaries(
      scope: Scope.new!(%SystemActor{org_id: organization_id, role: :salary_matcher}, organization_id)
    )
  end
end
