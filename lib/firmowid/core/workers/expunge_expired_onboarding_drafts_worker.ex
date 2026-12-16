defmodule Firmowid.Core.Workers.ExpungeExpiredOnboardingDraftsWorker do
  @moduledoc """
  Deletes the onboarding drafts that nobody has changed for 30 days, the moment they stop
  opening (see `Firmowid.Core.OnboardingDraft`).
  """

  use Oban.Worker, queue: :default, max_attempts: 3

  alias Ash.BulkResult
  alias Firmowid.Core
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{}) do
    scope = %Scope{
      actor: %SystemActor{org_id: nil, role: :onboarding_draft_expunger},
      tenant: nil
    }

    OnboardingDraft
    |> Ash.Query.new()
    |> Core.expunge_onboarding_drafts(
      scope: scope,
      bulk_options: [read_action: :expired, strategy: [:atomic], return_errors?: true]
    )
    |> case do
      %BulkResult{status: :success} -> :ok
      %BulkResult{errors: errors} -> {:error, Ash.Error.to_error_class(errors)}
    end
  end
end
