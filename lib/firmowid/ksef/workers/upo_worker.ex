defmodule Firmowid.Ksef.Workers.UpoWorker do
  @moduledoc """
  Keeps the UPO of a sales invoice KSeF accepted, so that it can be downloaded also after the
  organization disconnects from KSeF. The invoice does not depend on it: when no UPO is kept, a
  download asks KSeF again (`Firmowid.Invoicing.Services.KsefDocument.fetch_upo/1`).
  """

  use Oban.Worker, queue: :ksef_fetch, max_attempts: 5

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.KsefDocument
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  # Longer than a deploy, during which the previous release, without this worker, takes jobs too.
  @delay_seconds 300

  @doc "Queues keeping the UPO of an invoice KSeF has just accepted."
  @spec enqueue!(SalesInvoice.t()) :: Oban.Job.t()
  def enqueue!(%SalesInvoice{} = invoice) do
    %{"organization_id" => invoice.organization_id, "sales_invoice_id" => invoice.id}
    |> new(schedule_in: @delay_seconds)
    |> Firmowid.Oban.insert!(skip_organization_id: true)
  end

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{args: %{"organization_id" => organization_id, "sales_invoice_id" => sales_invoice_id}}) do
    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :sales_invoice_processor},
      tenant: organization_id
    }

    case sales_invoice_id |> SalesInvoice.by_id!(scope: scope) |> KsefDocument.fetch_upo() do
      {:ok, _upo} -> :ok
      {:error, reason} when reason in [:rate_limited, :unavailable] -> {:error, reason}
      {:error, reason} -> {:cancel, reason}
    end
  end
end
