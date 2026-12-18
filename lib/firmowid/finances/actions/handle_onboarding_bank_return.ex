defmodule Firmowid.Finances.Actions.HandleOnboardingBankReturn do
  @moduledoc """
  Takes a visitor of the sign-up flow back from the bank and records the outcome in their draft.

  The draft is found by the requisition GoCardless sent the visitor back with. Only a draft still
  `:connecting` its bank answers, so a repeated or late return changes nothing. GoCardless is
  always asked for the requisition's status: the `error` in the return address, which anyone can
  edit, never undoes linked accounts. It is reported like one of an organization
  (`Firmowid.Finances.Changes.ReportFailedConnection`) and fails a requisition GoCardless has not
  linked, since GoCardless keeps a cancelled consent processing for good. Without an error, a
  requisition still processing gets a bounded re-check
  (`Firmowid.Finances.Workers.OnboardingRequisitionCheckWorker`). The accounts are created after
  the company is founded, when the requisition is adopted and its status check runs.
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Core
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Finances.Changes.ReportFailedConnection
  alias Firmowid.Finances.GoCardless.ApiClient
  alias Firmowid.Finances.Workers.OnboardingRequisitionCheckWorker
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @impl true
  def run(input, _opts, _context) do
    %{requisition_id: requisition_id, error: error, details: details} = input.arguments

    case Core.get_onboarding_draft_by_bank_requisition(requisition_id, scope: scope()) do
      {:ok, %OnboardingDraft{bank_state: :connecting} = draft} -> handle(draft, error, details)
      {:ok, %OnboardingDraft{} = draft} -> {:ok, outcome(draft)}
      {:ok, nil} -> {:ok, nil}
    end
  end

  defp handle(draft, error, details) do
    if error,
      do: ReportFailedConnection.report_return_error(draft.bank_requisition_id, nil, error, details)

    case ApiClient.with_token_refresh(fn ->
           ApiClient.get_requisition(draft.bank_requisition_id)
         end) do
      {:ok, %{"status" => "LN"}} -> record(draft, :connected)
      {:ok, %{"status" => status}} when status in ["RJ", "EX"] -> record(draft, :failed)
      {:ok, _processing} when is_binary(error) -> record(draft, :failed)
      {:ok, _processing} -> recheck(draft)
      {:error, reason} when reason in [:not_found, :expired_eua] -> record(draft, :failed)
      {:error, _reason} = error -> error
    end
  end

  defp recheck(draft) do
    with {:ok, _job} <- OnboardingRequisitionCheckWorker.enqueue(draft, 0),
         do: {:ok, outcome(draft)}
  end

  # The visitor may have skipped the bank or chosen another while GoCardless answered: the draft
  # no longer waits for this requisition, and the return is one no draft waits for.
  defp record(draft, state) do
    case Core.record_onboarding_draft_bank_result(
           draft,
           draft.bank_requisition_id,
           %{bank_state: state},
           scope: scope()
         ) do
      {:ok, draft} -> {:ok, outcome(draft)}
      {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{}]}} -> {:ok, nil}
      {:error, _error} = error -> error
    end
  end

  defp outcome(draft), do: %{draft_id: draft.id, bank_state: draft.bank_state}

  defp scope, do: %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_connection}, tenant: nil}
end
