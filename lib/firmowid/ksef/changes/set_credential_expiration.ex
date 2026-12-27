defmodule Firmowid.Ksef.Changes.SetCredentialExpiration do
  @moduledoc """
  Persists non-sensitive expiration metadata: the `token_valid_until` argument, which carries
  the day KSeF gave for a token, or else what the credential material tells.
  """

  use Ash.Resource.Change

  alias Firmowid.Ksef.CredentialMetadata

  @impl true
  def change(changeset, _opts, _context) do
    expires_on =
      Ash.Changeset.get_argument(changeset, :token_valid_until) ||
        CredentialMetadata.expires_on(%{
          auth_type: Ash.Changeset.get_attribute(changeset, :auth_type),
          credentials: Ash.Changeset.get_attribute(changeset, :credentials)
        })

    Ash.Changeset.force_change_attribute(changeset, :expires_on, expires_on)
  end
end
