defmodule Firmowid.Ksef.Actions.RequestOnboardingDocument do
  @moduledoc """
  Prepares the KSeF authentication request a visitor of the sign-up flow signs with Profil Zaufany.

  The request names the draft's NIP, so no organization is needed. The challenge KSeF gave is
  kept in the draft, and the signed document must answer it.
  """
  use Ash.Resource.Actions.Implementation

  alias Firmowid.Core
  alias Firmowid.Ksef.Services.ApiClient
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @impl true
  def run(input, _opts, _context) do
    %{draft: draft} = input.arguments
    scope = %Scope{actor: %SystemActor{org_id: nil, role: :onboarding_connection}, tenant: nil}

    with {:ok, %{challenge: challenge}} <- ApiClient.get_auth_challenge(),
         {:ok, _draft} <-
           Core.record_onboarding_draft_ksef_challenge(draft, %{ksef_challenge: challenge}, scope: scope) do
      {:ok, ApiClient.prepare_auth_token_request(draft.nip, challenge)}
    end
  end
end
