defmodule Firmowid.Ksef.Validations.ValidateOnboardingSignedAuthTokenRequest do
  @moduledoc """
  Validates the signed KSeF AuthTokenRequest a visitor uploads in the sign-up flow, before any
  organization exists.

  The document must answer the challenge the draft was given with the unsigned request and name
  the draft's NIP, exactly as `Firmowid.Ksef.Validations.ValidateSignedAuthTokenRequest` checks
  it for an organization.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Ksef.Validations.ValidateSignedAuthTokenRequest

  @impl true
  def validate(changeset, _opts, _context) do
    xml = Ash.Changeset.get_argument(changeset, :signed_auth_token_request)
    %{nip: nip, ksef_challenge: challenge} = changeset.data

    case ValidateSignedAuthTokenRequest.validate_document(xml, challenge, nip) do
      :ok ->
        :ok

      {:error, reason} ->
        {:error,
         field: :signed_auth_token_request,
         message: gettext_noop("is not a valid signed KSeF authentication request"),
         vars: [reason: reason]}
    end
  end
end
