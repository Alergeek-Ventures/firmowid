defmodule Firmowid.Core.User.Changes.ConnectGoogleToSignedInAccount do
  @moduledoc """
  Keeps a Google sign-in of an already signed-in account, which connects Google in the
  settings, on that account.

  The strategy finds the account by the Google account alone, so without this it would
  create or sign in to another one. A Google account with another address, or one connected
  to another account, ends in an `OtherAccount` error. It does not say which of them it was,
  so the settings do not tell whether an address has an account.

  The strategy also allows one Google identity per account, so the one connected before is
  removed here, in the action's transaction: it stays when the new one is not connected.
  It must run before `AshAuthentication.Strategy.OAuth2.IdentityChange`, and before
  `RejectBlockedGoogleAccount`, whose error signs out and names the other account's block.
  """
  use Ash.Resource.Change

  alias AshAuthentication.Strategy.OAuth2
  alias Firmowid.Core
  alias Firmowid.Core.User
  alias Firmowid.Core.UserIdentity

  require Ash.Query

  defmodule OtherAccount do
    @moduledoc "A Google account that does not belong to the signed-in account."
    use Splode.Error, fields: [], class: :forbidden

    @impl true
    def message(_error), do: "The Google account does not belong to the signed-in account"
  end

  @doc false
  @impl true
  def change(changeset, _opts, %{actor: %User{} = user}) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      uid = changeset |> Ash.Changeset.get_argument(:user_info) |> OAuth2.uid_from_user_info()

      if own_address?(changeset, user) and not connected_to_other?(uid, user) do
        disconnect_previous(uid, user)
        changeset
      else
        Ash.Changeset.add_error(changeset, OtherAccount.exception([]))
      end
    end)
  end

  def change(changeset, _opts, _context), do: changeset

  defp own_address?(changeset, user),
    do: Ash.CiString.compare(Ash.Changeset.get_attribute(changeset, :email), user.email) == :eq

  # Read in the authentication context, as the user may not see another account's identity.
  defp connected_to_other?(uid, user) do
    UserIdentity
    |> Ash.Query.filter(strategy == "google" and uid == ^uid and user_id != ^user.id)
    |> Ash.Query.set_context(%{private: %{ash_authentication?: true}})
    |> Ash.exists?()
  end

  defp disconnect_previous(uid, user) do
    user.id
    |> Core.read_user_identity_for_strategy!("google", actor: user)
    |> Enum.reject(&(&1.uid == uid))
    |> Enum.each(&UserIdentity.destroy!(&1, actor: user))
  end
end
