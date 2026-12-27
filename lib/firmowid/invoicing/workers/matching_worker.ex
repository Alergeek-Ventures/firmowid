defmodule Firmowid.Invoicing.Workers.MatchingWorker do
  @moduledoc """
  Oban worker that runs invoice-to-transaction matching.

  Handles two kinds of jobs:

    * `"matching"` (cron) — enqueues one `"match_organization"` job per organization,
    * `"match_organization"` — matches all pending cost and sales invoices of one
      organization, skips the transfers to payees that never send an invoice and returns those of
      a payee that has a document after all.

  Matching after a new cost invoice or a bank sync runs in the listeners of
  `Firmowid.Invoicing.Signals.cost_invoice_created` and
  `Firmowid.Finances.Signals.bank_account_synced`.
  """

  use Oban.Worker, queue: :invoicing

  alias Firmowid.Core.Organization
  alias Firmowid.Invoicing.HistoryReconciliation
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.NeverInvoiced
  alias Firmowid.Invoicing.Workers.HistoryReconciliationWorker
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Logger

  # Only one such job per organization waits in the queue at a time, so a slow
  # run does not pile up hourly cron jobs.
  defp organization_job(organization_id) do
    new(%{name: "match_organization", organization_id: organization_id},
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

    Enum.each(organization_ids, fn organization_id ->
      organization_id
      |> organization_job()
      |> Firmowid.Oban.insert!(skip_organization_id: true)
    end)
  end

  def perform(%Oban.Job{args: %{"name" => "match_organization", "organization_id" => organization_id}}) do
    Logger.info("Matching invoices for organization #{organization_id}")

    scope = InvoiceMatching.matcher_scope(organization_id)

    # An import committed as the reconciliation finished leaves its invoices to this hourly pass.
    if HistoryReconciliation.awaiting?(scope),
      do: {:ok, _job} = HistoryReconciliationWorker.enqueue(organization_id)

    InvoiceMatching.match_cost_invoices(scope)
    InvoiceMatching.match_sales_invoices(scope)

    # After matching, so that a transfer that fits an invoice is not skipped.
    NeverInvoiced.skip(scope)
    :ok
  end
end
