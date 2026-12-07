defmodule Firmowid.Core.Member.Management do
  @moduledoc """
  Listing memberships for employee management and detaching one when its account
  is closed. A detached membership has no account (`user_id` is nil) and stays
  archived, so the employer keeps every record it collected about the person.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Core.User
  alias Firmowid.LocalDate

  actions do
    create :create do
      description "Add a user to the organization, restoring their archived membership."
      accept [:user_id, :role, :name]
      upsert? true
      upsert_identity :unique_user
      upsert_fields [:role, :archived_at, :suspended_by_plan_at]
      change set_attribute(:archived_at, nil)
      change set_attribute(:suspended_by_plan_at, nil)
    end

    read :active do
      description "List the account's active members across organizations, most recently updated first."
      multitenancy :bypass

      argument :user_id, :uuid, allow_nil?: false

      filter expr(user_id == ^arg(:user_id) and is_nil(archived_at))

      # The most recently updated first: it is the default organization.
      prepare build(sort: [updated_at: :desc, id: :desc])
    end

    read :for_account_cleanup do
      description "List every membership of the account, archived or not, for account cleanup."
      multitenancy :bypass

      argument :user_id, :uuid, allow_nil?: false

      filter expr(user_id == ^arg(:user_id))
    end

    read :for_account_deletion do
      description "Lock, by id, every membership deleting the account changes: its own and those in organizations it owns."
      multitenancy :bypass

      argument :user_id, :uuid, allow_nil?: false

      filter expr(user_id == ^arg(:user_id) or exists(organization, owner_id == ^arg(:user_id)))
      prepare build(select: [:id], sort: [id: :asc], lock: :for_update)
    end

    read :list_management do
      description "List the organization's memberships for employee management, archived and closed accounts included."

      argument :search, :string do
        description "Part of the member's name or of their account's email address."
      end

      argument :status, :atom do
        constraints one_of: [:active, :archived]
      end

      prepare build(load: [:user, avatar_blob: [:url]])

      prepare build(filter: expr(contains(name, ^arg(:search)) or contains(user.email, ^arg(:search)))) do
        where present(:search)
      end

      prepare build(filter: expr(is_nil(archived_at))) do
        where argument_equals(:status, :active)
      end

      prepare build(filter: expr(not is_nil(archived_at))) do
        where argument_equals(:status, :archived)
      end
    end

    update :detach do
      description "Detach the membership from a deleted account, archiving it while keeping every record."
      accept []
      require_atomic? false
      multitenancy :bypass

      change fn changeset, context ->
        # The account is gone after this update, so read its address first: it is the only
        # name left to show the person by.
        changeset =
          changeset
          |> fill_blank_name_from_account(context)
          |> Ash.Changeset.force_change_attribute(:user_id, nil)

        # Archive a membership that is still active; an already archived one keeps its
        # date, which says when it ended.
        if is_nil(Ash.Changeset.get_attribute(changeset, :archived_at)) do
          Ash.Changeset.force_change_attribute(changeset, :archived_at, LocalDate.today())
        else
          changeset
        end
      end
    end
  end

  policies do
    # The deleted account detaches the memberships it keeps outside the organizations
    # it owns; its cleanup scope names that account.
    bypass [
      {SystemActorRole, roles: [:account_cleanup]},
      action([:read, :for_account_cleanup, :detach])
    ] do
      authorize_if expr(user_id == ^actor(:user_id))
    end

    # Deleting the account deletes the organizations it owns, with their members.
    bypass [{SystemActorRole, roles: [:account_cleanup]}, action(:for_account_deletion)] do
      authorize_if expr(
                     user_id == ^actor(:user_id) or
                       exists(organization, owner_id == ^actor(:user_id))
                   )
    end
  end

  defp fill_blank_name_from_account(changeset, context) do
    name = Ash.Changeset.get_attribute(changeset, :name)

    if is_nil(name) or String.trim(to_string(name)) == "" do
      put_account_email(changeset, context)
    else
      changeset
    end
  end

  defp put_account_email(changeset, context) do
    with user_id when is_binary(user_id) <- Ash.Changeset.get_attribute(changeset, :user_id),
         {:ok, %{email: email}} when not is_nil(email) <-
           User.get(user_id, actor: context.actor, not_found_error?: false) do
      Ash.Changeset.force_change_attribute(changeset, :name, to_string(email))
    else
      _missing_account -> changeset
    end
  end
end
