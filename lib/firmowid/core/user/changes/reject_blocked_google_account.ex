defmodule Firmowid.Core.User.Changes.RejectBlockedGoogleAccount do
  @moduledoc """
  Stops a Google sign-in of a blocked account (the User `:access_block` calculation) whose
  Google identity is already linked, with an `AccessBlocked` error the sign-in callback
  turns into the page explaining the block.

  The strategy resolves such a sign-in to the account linked to the identity, but
  `RequireActiveAccount` hides a blocked account from that read, so the strategy would
  reject the sign-in without a reason. A blocked account signing in with Google for the first
  time gets past the strategy, and the callback explains the block from its result.
  It must run before `AshAuthentication.Strategy.OAuth2.IdentityChange`.
  """
  use Ash.Resource.Change

  alias AshAuthentication.Strategy.OAuth2
  alias Firmowid.Core.User
  alias Firmowid.Core.UserIdentity
  alias Firmowid.SystemActor

  require Ash.Query

  defmodule AccessBlocked do
    @moduledoc "A Google sign-in of a blocked account, with the account and its block."
    use Splode.Error, fields: [:user, :block], class: :forbidden

    @impl true
    def message(%{block: block}), do: "The account is blocked: #{block}"
  end

  @doc false
  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      uid = changeset |> Ash.Changeset.get_argument(:user_info) |> OAuth2.uid_from_user_info()

      case uid && blocked_account(uid) do
        %User{access_block: block} = user ->
          Ash.Changeset.add_error(changeset, AccessBlocked.exception(user: user, block: block))

        _none ->
          changeset
      end
    end)
  end

  # Anything but a blocked account, including an identity without one, is left to the strategy.
  # The account is read as a system actor rather than in the authentication context, which
  # hides a blocked account; the block itself is computed as the account, like at sign-in.
  defp blocked_account(uid) do
    with {:ok, %UserIdentity{user_id: user_id}} when not is_nil(user_id) <- identity(uid),
         actor = %SystemActor{org_id: nil, role: :blocked_sign_in, user_id: user_id},
         {:ok, %User{} = user} <- User.get(user_id, actor: actor, not_found_error?: false),
         {:ok, %User{access_block: block} = user} when not is_nil(block) <-
           Ash.load(user, :access_block, actor: user) do
      user
    else
      _not_blocked -> nil
    end
  end

  defp identity(uid) do
    UserIdentity
    |> Ash.Query.filter(strategy == "google" and uid == ^uid)
    |> Ash.Query.set_context(%{private: %{ash_authentication?: true}})
    |> Ash.read_one()
  end
end
