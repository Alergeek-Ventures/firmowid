defmodule Firmowid.Core.Member.Joining do
  @moduledoc """
  Joining an account to an organization: the create action that starts or restores
  its membership, the read the join locks and re-reads it by, and the notification
  the employee list refreshes on. `Firmowid.Core.join_organization/4` runs it when
  an invitation is accepted and when the account creates the organization.

  A membership goes through these states:

  | State | Transition | Action |
  | --- | --- | --- |
  | none | becomes active | `:join`, also when the account creates the organization |
  | active | becomes archived | `:archive`, which `by_plan?` marks with `suspended_by_plan_at` too |
  | archived | becomes active again | `:unarchive` by an admin or a higher plan, or `:join` with a new invitation |
  | active or archived | becomes detached | `:detach` when the account is closed: `user_id` becomes nil, and joining again creates a new membership |
  | any | is removed | `:destroy` when the organization is deleted |
  """
  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias Firmowid.Checks.SystemActorRole

  actions do
    create :join do
      description "Join the user to the organization, restoring their archived membership."
      accept [:user_id, :role, :name]
      upsert? true
      upsert_identity :unique_user
      upsert_fields [:role, :archived_at, :suspended_by_plan_at]
      change set_attribute(:archived_at, nil)
      change set_attribute(:suspended_by_plan_at, nil)
      change Firmowid.Core.Changes.LockJoinOrder
    end

    read :for_join do
      description "List the account's memberships in the tenant organization."
      argument :user_id, :uuid, allow_nil?: false

      filter expr(user_id == ^arg(:user_id))
    end
  end

  policies do
    bypass [{SystemActorRole, roles: [:organization_join]}, action(:join)] do
      forbid_unless changing_attributes(user_id: [to: actor(:user_id)])

      authorize_if expr(^tenant() == ^actor(:org_id))
    end

    bypass [{SystemActorRole, roles: [:organization_join]}, action(:for_join)] do
      authorize_if expr(user_id == ^actor(:user_id) and organization_id == ^actor(:org_id))
    end
  end

  pub_sub do
    module FirmowidWeb.Core.Endpoint
    prefix "member"

    # The employee list refreshes right after someone joins through an invitation.
    publish :join, ["joined", :_tenant]
  end
end
