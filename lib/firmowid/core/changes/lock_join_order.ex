defmodule Firmowid.Core.Changes.LockJoinOrder do
  @moduledoc """
  Takes the locks joining an organization takes, in the repository's lock order
  (see `Firmowid.Core`), and rejects joining an organization the account is
  already active in: joining again would change its role there.

  The account's membership in the organization is locked before the account, so
  a join queues on the memberships and accounts of a concurrent archival,
  account deletion or plan change instead of holding its own locks while it
  waits for theirs. The second read is a new statement: it sees the membership
  a concurrent join by the same account committed while this one waited for the
  account, so two joins without a membership yet do not both restore it.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidChanges
  alias Firmowid.Core
  alias Firmowid.Core.Member
  alias Firmowid.Core.User

  @doc false
  @impl true
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      user_id = Ash.Changeset.get_attribute(changeset, :user_id)
      organization_id = changeset.tenant
      opts = [tenant: organization_id, actor: context.actor]

      with {:ok, _members} <-
             Member.list_for_join(
               user_id,
               opts ++ [query: Ash.Query.lock(Member, :for_update)]
             ),
           {:ok, _user} <- lock_account(user_id),
           {:ok, members} <- Member.list_for_join(user_id, opts),
           false <- Enum.any?(members, &is_nil(&1.archived_at)) do
        changeset
      else
        true ->
          Ash.Changeset.add_error(
            changeset,
            InvalidChanges.exception(
              fields: [:organization_id],
              message: gettext_noop("You already belong to this organization.")
            )
          )

        {:error, error} ->
          Ash.Changeset.add_error(changeset, error)
      end
    end)
  end

  # An authentication read: it only locks the row and grants nothing else. Creating
  # an organization already holds the owner's row for its foreign key (FOR KEY SHARE),
  # which FOR NO KEY UPDATE does not conflict with; it still queues behind another
  # join of the account and behind its deletion.
  defp lock_account(user_id) do
    Core.get_user(user_id,
      query: Ash.Query.lock(User, "FOR NO KEY UPDATE"),
      context: %{private: %{ash_authentication?: true}}
    )
  end
end
