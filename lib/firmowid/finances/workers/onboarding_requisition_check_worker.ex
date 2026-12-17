defmodule Firmowid.Finances.Workers.OnboardingRequisitionCheckWorker do
  @moduledoc """
  Re-checks a sign-up visitor's GoCardless requisition while GoCardless is still processing the
  consent at the moment it sends the visitor back.

  Firmowid.Finances.Actions.HandleOnboardingBankReturn enqueues the first check when the return
  finds no final status; each check asks GoCardless again and, while the status is still
  processing, enqueues the next one a minute later. A final status is handed to that same action,
  which records it in the draft and broadcasts it to the bank step. The chain stops after ten
  checks: the draft stays :connecting, so its visitor can go on, and a requisition adopted by
  the founded company is checked by the organization's own status check from then on.

  A check works only on the requisition the draft is still connecting with; a draft that has
  moved on (skipped, connected, sent to another bank, or founded, so the company checks the
  requisition) cancels the chain.
  """

  use Oban.Worker,
    queue: :requisition_checks,
    max_attempts: 3

  alias Firmowid.Core
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Finances.GoCardless.ApiClient
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @interval_seconds 60
  @max_checks 10

  @doc "Enqueues a re-check of the draft's requisition in a minute, as check `attempt` of ten."
  @spec enqueue(OnboardingDraft.t(), non_neg_integer()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def enqueue(%OnboardingDraft{} = draft, attempt) do
    %{
      "draft_id" => draft.id,
      "requisition_id" => draft.bank_requisition_id,
      "attempt" => attempt
    }
    |> new(scheduled_at: DateTime.shift(DateTime.utc_now(), second: @interval_seconds))
    |> Firmowid.Oban.insert(skip_organization_id: true)
  end

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{args: %{"draft_id" => draft_id, "requisition_id" => requisition_id} = args}) do
    attempt = args["attempt"]

    case Core.get_onboarding_draft_for_connection(draft_id, scope: scope()) do
      {:ok,
       %OnboardingDraft{
         bank_state: :connecting,
         bank_requisition_id: ^requisition_id,
         founded_organization_id: nil
       } = draft} ->
        recheck(draft, requisition_id, attempt)

      {:ok, _gone_or_moved_on} ->
        {:cancel, :draft_changed}
    end
  end

  # A final status belongs to the return action, which records it in the draft. Processing spends
  # one of the bounded checks; a failure of GoCardless is Oban's to retry and report.
  defp recheck(draft, requisition_id, attempt) do
    case ApiClient.with_token_refresh(fn -> ApiClient.get_requisition(requisition_id) end) do
      {:ok, %{"status" => status}} when status in ["LN", "RJ", "EX"] -> record(requisition_id)
      {:ok, %{"status" => _processing}} -> again(draft, attempt)
      {:error, reason} when reason in [:not_found, :expired_eua] -> record(requisition_id)
      {:error, _reason} = error -> error
    end
  end

  defp record(requisition_id) do
    case Core.handle_onboarding_bank_return(requisition_id) do
      {:ok, _outcome} -> :ok
      {:error, _reason} = error -> error
    end
  end

  defp again(_draft, attempt) when attempt + 1 >= @max_checks, do: :ok

  defp again(draft, attempt) do
    case enqueue(draft, attempt + 1) do
      {:ok, _job} -> :ok
      {:error, _reason} = error -> error
    end
  end

  defp scope, do: %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_connection}, tenant: nil}
end
