defmodule Firmowid.Ksef.Workers.HistoryImportWorker do
  @moduledoc """
  Fetches an organization's KSeF history since `Firmowid.Ksef.history_start/0` once the fetch it may
  be running has finished: two fetches of one organization would import its invoices out of order.
  A migration queues it for the organizations connected before fetches reached that far back.
  """

  use Oban.Worker, queue: :ksef_fetch, max_attempts: 3

  alias Firmowid.Ksef
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @wait_seconds 300

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"organization_id" => organization_id}}) do
    scope = %Scope{
      actor: %SystemActor{org_id: organization_id, role: :ksef_session},
      tenant: organization_id
    }

    if Ksef.fetching_invoices?(scope),
      do: {:snooze, @wait_seconds},
      else: Ksef.fetch_invoices(Ksef.history_start(), scope)
  end
end
