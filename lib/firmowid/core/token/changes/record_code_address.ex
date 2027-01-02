defmodule Firmowid.Core.Token.Changes.RecordCodeAddress do
  @moduledoc """
  Records the address a sign-in code was sent to with its stored token.

  The strategy stores a code under a hash of the address and the code, with a subject
  shared by all codes, since a code may be for an address without an account. The address
  in `extra_data` is what lets a person's codes be revoked together (see
  `Firmowid.Core.User.Changes.RevokeAuthentication.revoke_sign_in_codes/2`). The User
  `:request_otp` action passes it in the shared context.
  """

  use Ash.Resource.Change

  @doc "An address in the form it is recorded in: the case it was typed in does not matter."
  @spec normalize(Ash.CiString.t() | String.t()) :: String.t()
  def normalize(address), do: address |> to_string() |> String.downcase()

  @doc false
  @impl true
  def change(changeset, _opts, _context) do
    %{shared: %{sign_in_code_address: address}} = changeset.context

    Ash.Changeset.force_change_attribute(changeset, :extra_data, %{
      "address" => normalize(address)
    })
  end
end
