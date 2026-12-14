defmodule Firmowid.Core.User.Changes.ClaimUnconfirmedAccount do
  @moduledoc """
  Hands an unconfirmed account to whoever signs in with a code sent to its address.

  Anyone can register a password account for an address they do not own. The code proves
  the mailbox, so like a password reset it confirms the account and drops the password set
  before, with its sessions and connections (the User `:claim_unconfirmed` action). The
  claim runs before the strategy checks the code, in the same transaction: a wrong code
  rolls it back, and the session the code signs in with is issued after the old ones are
  revoked.
  """
  use Ash.Resource.Change

  alias Firmowid.Core.User

  @doc false
  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, user ->
      if is_nil(user.confirmed_at), do: claim(user), else: {:ok, user}
    end)
  end

  # Only the skipped conflict with an existing account can be unconfirmed: a new one is
  # confirmed on creation. The result keeps its :upsert_skipped metadata, which tells the
  # sign-in callback that the account already existed.
  defp claim(user) do
    with {:ok, claimed} <-
           User.claim_unconfirmed(user, context: %{private: %{ash_authentication?: true}}) do
      {:ok, Ash.Resource.put_metadata(claimed, :upsert_skipped, true)}
    end
  end
end
