defmodule Firmowid.Finances.Actions.StartOnboardingRequisition do
  @moduledoc """
  Creates the GoCardless requisition for a visitor of the sign-up flow and ties it to their draft.

  No organization exists yet, so nothing is stored but the requisition's id in the draft. The
  organization founded from the draft adopts it (see `Firmowid.Core.OnboardingDraft.Connections`).
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Core
  alias Firmowid.Finances.GoCardless.ApiClient
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Logger

  @impl true
  def run(input, _opts, _context) do
    %{
      draft: draft,
      institution_id: institution_id,
      max_transaction_days: max_days,
      return_url: return_url
    } =
      input.arguments

    scope = %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_connection}, tenant: nil}

    with {:ok, requisition} <- ApiClient.create_requisition(institution_id, max_days, return_url),
         {:ok, _draft} <-
           Core.record_onboarding_draft_bank(
             draft,
             %{bank_state: :connecting, bank_requisition_id: requisition["id"]},
             scope: scope
           ) do
      Logger.info("Created requisition",
        requisition_id: requisition["id"],
        institution_id: institution_id
      )

      {:ok, requisition["link"]}
    end
  end
end
