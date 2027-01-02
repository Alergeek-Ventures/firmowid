defmodule Firmowid.Core.User.Changes.RevokeEmailedAccessOnEmailChange do
  @moduledoc """
  Revokes the password reset links and sign-in codes sent before a confirmed change of the
  account's address.

  Only what was sent by email ends: the sessions and the connected applications stay.
  Confirming the account's first address changes nothing and revokes nothing.
  """

  use Ash.Resource.Change

  alias Ash.Resource.Change.Context
  alias Firmowid.Core.User.Changes.RevokeAuthentication

  @doc false
  @impl true
  @spec change(Ash.Changeset.t(), keyword(), Context.t()) :: Ash.Changeset.t()
  def change(changeset, _opts, context) do
    # The confirmation takes the new address from its token in a `before_action` hook, so
    # whether the address changes is known only afterwards.
    Ash.Changeset.after_action(changeset, fn changeset, user ->
      if Ash.Changeset.changing_attribute?(changeset, :email),
        do: revoke(changeset.data.email, user, context),
        else: {:ok, user}
    end)
  end

  defp revoke(previous_email, user, context) do
    with :ok <- RevokeAuthentication.revoke_reset_links(user, context),
         :ok <- RevokeAuthentication.revoke_sign_in_codes([previous_email, user.email], context) do
      {:ok, user}
    end
  end
end
