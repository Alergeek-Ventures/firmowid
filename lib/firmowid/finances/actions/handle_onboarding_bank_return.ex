defmodule Firmowid.Finances.Actions.HandleOnboardingBankReturn do
  @moduledoc """
  Takes a visitor of the sign-up flow back from the bank and records the outcome in their draft.

  The draft is found by the requisition GoCardless sent the visitor back with. Only a draft still
  `:connecting` its bank answers, so a repeated or late return changes nothing. With an error the
  bank is `:failed` and the failure is reported like one of an organization
  (`Firmowid.Finances.Changes.ReportFailedConnection`); without one GoCardless is asked once for the
  requisition's status. The accounts are created after the company is founded, when the
  requisition is adopted and its status check runs.
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Core
  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Finances.Changes.ReportFailedConnection
  alias Firmowid.Finances.GoCardless.ApiClient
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

  defp handle(draft, nil, _details) do
    case ApiClient.with_token_refresh(fn ->
           ApiClient.get_requisition(draft.bank_requisition_id)
         end) do
      {:ok, %{"status" => "LN"}} -> record(draft, %{bank_state: :connected})
      {:ok, %{"status" => status}} when status in ["RJ", "EX"] -> record(draft, failed())
      {:ok, _processing} -> {:ok, outcome(draft)}
      {:error, reason} when reason in [:not_found, :expired_eua] -> record(draft, failed())
      {:error, _reason} = error -> error
    end
  end

  defp handle(draft, error, details) do
    ReportFailedConnection.report_return_error(draft.bank_requisition_id, nil, error, details)
    record(draft, failed())
  end

  defp failed, do: %{bank_state: :failed, bank_requisition_id: nil}

  defp record(draft, attrs) do
    with {:ok, draft} <- Core.record_onboarding_draft_bank(draft, attrs, scope: scope()),
         do: {:ok, outcome(draft)}
  end

  defp outcome(draft), do: %{draft_id: draft.id, bank_state: draft.bank_state}

  defp scope, do: %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_connection}, tenant: nil}
end
