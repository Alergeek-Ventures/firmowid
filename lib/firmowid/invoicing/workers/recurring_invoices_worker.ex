defmodule Firmowid.Invoicing.Workers.RecurringInvoicesWorker do
  @moduledoc """
  Adds the occurrences of recurring invoices that came into view and issues those of automatic cycles
  whose day has come (`Firmowid.Invoicing.RecurringInvoice`).

  The daily cron run (no args) queues one job per organization.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.RecurringInvoice.Occurrences
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"organization_id" => organization_id}}) do
    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :recurring_invoicer},
      tenant: organization_id
    }

    errors =
      Enum.flat_map(Invoicing.list_recurring_invoices!(scope: scope), fn cycle ->
        cycle
        |> Invoicing.refresh_recurring_invoice!(scope: scope)
        |> Occurrences.issue_due(scope: scope)
      end)

    # The job runs again and passes over what was issued.
    case errors do
      [] -> :ok
      [error | _others] -> raise error
    end
  end

  def perform(%Oban.Job{}), do: Firmowid.Oban.insert_per_organization(__MODULE__)
end
