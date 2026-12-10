defmodule Firmowid.Invoicing.Workers.ExpungeAbandonedWizardStatesWorker do
  @moduledoc """
  Deletes the sales invoice wizard states, with their items, that nobody has changed for 30 days.

  Every visit to the creator starts a state, and most are never issued.
  """

  use Oban.Worker, queue: :default, max_attempts: 3

  alias Ash.BulkResult
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{}) do
    scope = %Scope{actor: %SystemActor{org_id: nil, role: :wizard_state_expunger}, tenant: nil}

    WizardState
    |> Ash.Query.new()
    |> Invoicing.expunge_wizard_states(
      scope: scope,
      bulk_options: [read_action: :abandoned, strategy: [:atomic], return_errors?: true]
    )
    |> case do
      %BulkResult{status: :success} -> :ok
      %BulkResult{errors: errors} -> {:error, Ash.Error.to_error_class(errors)}
    end
  end
end
