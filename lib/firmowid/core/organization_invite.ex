defmodule Firmowid.Core.OrganizationInvite do
  @moduledoc """
  Ash resource for organization invites.

  Each invite has a unique code, an expiration date, and tracks who issued it and
  (optionally) who consumed it.

  | State | Meaning |
  | --- | --- |
  | pending | unconsumed and not expired (`expires_at` in the future) |
  | consumed | `consumed_at` and `consumed_by_id` set; the person joined the organization |
  | expired | `expires_at` has passed |
  | revoked | the row is deleted, one invite by an admin, or every pending one by `Firmowid.Core.revoke_pending_invites/1` when a member is archived |

  Scoped by `organization_id` (attribute multitenancy).
  """
  use Ash.Resource,
    domain: Firmowid.Core,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Core
  alias Firmowid.Core.Organization
  alias Firmowid.Core.User
  alias Firmowid.Core.UserRole
  alias Firmowid.Resource

  require Resource

  postgres do
    table "organization_invites"
    repo Firmowid.Repo
  end

  actions do
    defaults [:read]

    create :create do
      description "Create a new invitation for joining an organization."
      accept [:role]

      change relate_actor(:issued_by)

      change fn changeset, _context ->
        invite_code =
          20
          |> :crypto.strong_rand_bytes()
          |> Base.url_encode64()

        expires_at =
          DateTime.utc_now()
          |> DateTime.shift(week: 1)
          |> DateTime.truncate(:second)

        changeset
        |> Ash.Changeset.change_attribute(:invite_code, invite_code)
        |> Ash.Changeset.change_attribute(:expires_at, expires_at)
      end
    end

    read :read_by_code do
      description "Fetch an active, unconsumed invite by its public code."
      argument :invite_code, :string, allow_nil?: false, sensitive?: true
      multitenancy :allow_global

      filter expr(
               invite_code == ^arg(:invite_code) and
                 is_nil(consumed_by_id) and
                 is_nil(consumed_at) and
                 expires_at > now()
             )
    end

    update :consume do
      description "Consume an invite and join the invited user to the organization."
      accept []
      require_atomic? false

      argument :name, :string,
        allow_nil?: false,
        description: "The joining person's name, stored on their member."

      # Joining first locks the person's membership in the organization and then the
      # person, in the lock order of `Firmowid.Core`, before it writes the membership.
      change before_action(fn changeset, context ->
               case Core.join_organization(
                      context.actor.id,
                      changeset.data.organization_id,
                      changeset.data.role,
                      Ash.Changeset.get_argument(changeset, :name)
                    ) do
                 {:ok, _member} -> changeset
                 {:error, error} -> Ash.Changeset.add_error(changeset, error)
               end
             end)

      # The update only matches an unconsumed, unexpired row, so concurrent joins with
      # the same code cannot both consume it; the loser gets a stale-record error, which
      # rolls back the membership it joined.
      change filter(expr(is_nil(consumed_at) and expires_at > now()))
      change set_attribute(:consumed_by_id, actor(:id))
      change set_attribute(:consumed_at, &DateTime.utc_now/0)
    end

    destroy :destroy do
      description "Delete an organization invite."
    end
  end

  policies do
    # Default read — admin only (listing invites in org settings)
    policy action(:read) do
      authorize_if {ActorRole, role: :admin}
    end

    # Invite acceptance flow — anyone with the code can look up an invite
    policy action(:read_by_code) do
      authorize_if always()
    end

    # An invitation becomes a permanent membership, so a superuser working as an
    # admin (see `Firmowid.Core.impersonator_id/1`) cannot create one; the admin can.
    policy action_type(:create) do
      forbid_if expr(not is_nil(^actor([:__metadata__, :token_claims, "impersonator_id"])))
      authorize_if {ActorRole, role: :admin}
    end

    # The invite code identifies an invitation, which any authenticated user may
    # redeem for themselves (joining an organization they are already active in is
    # rejected by the member's `:join`). A superuser working as someone would join
    # another company as that person, so an entry cannot consume one.
    policy action(:consume) do
      forbid_if expr(not is_nil(^actor([:__metadata__, :token_claims, "impersonator_id"])))
      authorize_if actor_present()
    end

    # The plan limit archives members, which revokes the pending invites.
    policy action_type(:destroy) do
      authorize_if {ActorRole, role: :admin}
      authorize_if {SystemActorRole, roles: [:plan_limits]}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :expires_at, :utc_datetime, public?: true, allow_nil?: false
    attribute :consumed_at, :utc_datetime, public?: true

    # Whoever holds the code can join, so only the app's own screens show it: not public keeps
    # it out of every tool's results and filters, sensitive out of inspected records and logs.
    attribute :invite_code, :string, public?: false, sensitive?: true, allow_nil?: false

    attribute :role, :atom,
      public?: true,
      constraints: [one_of: UserRole.roles()],
      default: :employee

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Organization do
      allow_nil? false
    end

    belongs_to :issued_by, User do
      allow_nil? false
      attribute_writable? true
    end

    belongs_to :consumed_by, User do
      allow_nil? true
      attribute_writable? true
    end
  end

  calculations do
    # Whoever holds a valid code may see which company invites them before joining.
    calculate :organization_name, :string, expr(organization.display_name)
  end
end
