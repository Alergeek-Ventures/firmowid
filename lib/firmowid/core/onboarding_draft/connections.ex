defmodule Firmowid.Core.OnboardingDraft.Connections do
  @moduledoc """
  Hands the KSeF and bank connections of an onboarding draft over to the company founded from it.

  Both calls run as the `:onboarding_connection` system actor bound to the new organization, and
  start no request to KSeF or GoCardless: the credential is saved for the KSeF session worker
  and the requisition for the status check, which then run as for any organization. Callers run
  inside the transaction that founds the company.
  """

  alias Firmowid.Core.OnboardingDraft
  alias Firmowid.Finances.Requisition
  alias Firmowid.Ksef.Credential
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @doc """
  Saves the certificate a draft's KSeF connection verified as the credential of `organization_id`.
  A draft without a connected KSeF has nothing to hand over.
  """
  @spec attach_ksef(OnboardingDraft.t(), Ash.UUID.t()) :: :ok | {:error, term()}
  def attach_ksef(%OnboardingDraft{ksef_state: :connected} = draft, organization_id) do
    with {:ok, _credential} <-
           Credential.connect_onboarding_draft(draft.ksef_auth_type, draft.ksef_credentials,
             scope: scope(organization_id)
           ),
         do: :ok
  end

  def attach_ksef(%OnboardingDraft{}, _organization_id), do: :ok

  @doc """
  Saves the requisition a draft sent its visitor to the bank with as a pending requisition of
  `organization_id` and starts its status check, which creates the bank accounts once GoCardless
  has linked them. A draft whose bank was skipped or refused has nothing to hand over.
  """
  @spec attach_bank(OnboardingDraft.t(), Ash.UUID.t()) :: :ok | {:error, term()}
  def attach_bank(%OnboardingDraft{bank_state: state, bank_requisition_id: requisition_id}, organization_id)
      when state in [:connecting, :connected] and not is_nil(requisition_id) do
    with {:ok, _requisition} <-
           Requisition.adopt_from_onboarding(%{id: requisition_id}, scope: scope(organization_id)),
         do: :ok
  end

  def attach_bank(%OnboardingDraft{}, _organization_id), do: :ok

  defp scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :onboarding_connection},
      tenant: organization_id
    }
  end
end
