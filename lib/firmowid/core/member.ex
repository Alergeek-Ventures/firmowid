defmodule Firmowid.Core.Member do
  @moduledoc """
  A user's membership in an organization.

  The account (`User`) authenticates; the member is that person inside one
  organization and carries their name, avatar, role and profile details
  (contact, bank account, birthday, addresses) there. Created when the user
  creates or joins the organization and removed together with the organization.

  The account's non-archived members are its active ones: the account may work
  in each of their organizations and the session selects which one (see
  `Firmowid.Core.load_member/2`). Archiving a member detaches the account
  from that organization only: it keeps signing in and using its other
  organizations, but no longer reaches this one until it is restored.

  Deleting the account archives its memberships instead of deleting them, so the
  employer keeps the person's records (hours, leave, delegations, contracts,
  payroll). Such a member has no `user_id` and no account behind it: the profile
  shows for the employer, but nothing can sign in as it or be emailed through
  it, and joining again creates a new membership.

  Scoped by `organization_id` (attribute multitenancy).
  """
  use Ash.Resource,
    domain: Firmowid.Core,
    authorizers: [Ash.Policy.Authorizer],
    simple_notifiers: [Firmowid.Core.Member.Notifiers.DisconnectLiveSessions],
    fragments: [Firmowid.Core.Member.Persistence]

  alias Firmowid.Checks.OrganizationAdmin
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Core
  alias Firmowid.Core.Calculations.AcceptedLeaveDaysForYear
  alias Firmowid.Core.Calculations.SharedBirthday
  alias Firmowid.Core.UserRole
  alias Firmowid.Core.Validations.ValidateIban
  alias Firmowid.LocalDate
  alias Firmowid.Resource

  require Resource

  # The system actors that read a member's personal fields for their job.
  @personal_field_readers [
    :actor_member_loader,
    :organization_cleanup,
    :ksef_digest,
    :billing_snapshotter,
    :leave_notifier,
    :delegation_notifier,
    :hours_record_change_notifier,
    :document_blob_processor,
    :employment_contract_notifier
  ]

  # The same, plus the team presence and the welcome email, which show names.
  @name_readers [:presence_reader, :tax_forecaster, :welcome_mailer | @personal_field_readers]

  # The name, avatar and profile details carry the readers they had on the account:
  # the person, an organization admin, a superuser and the system actors that read
  # accounts. Other member readers (e.g. analysis) see only the membership itself.
  field_policies do
    private_fields :include

    field_policy :tax_profile do
      authorize_if expr(user_id == ^actor(:id))
      authorize_if OrganizationAdmin
      authorize_if {SystemActorRole, roles: [:document_blob_processor]}
    end

    field_policy [
      :display_name,
      :avatar_blob_id,
      :phone,
      :slack_url,
      :bank_account_number,
      :birthday,
      :birthday_visibility,
      :correspondence_address,
      :residence_address,
      :shared_birthday
    ] do
      authorize_if expr(user_id == ^actor(:id))
      authorize_if OrganizationAdmin
      authorize_if actor_attribute_equals(:system_role, :superuser)

      authorize_if {SystemActorRole, roles: @personal_field_readers}
    end

    # Not `display_name`: it falls back to the email.
    field_policy :name do
      authorize_if expr(user_id == ^actor(:id))
      authorize_if OrganizationAdmin
      authorize_if actor_attribute_equals(:system_role, :superuser)

      authorize_if {SystemActorRole, roles: @name_readers}
    end

    field_policy :* do
      authorize_if always()
    end
  end

  code_interface do
    define :create, action: :create
    define :list_active, action: :active, args: [:user_id]
    define :update_avatar, action: :update_avatar
    define :update_tax_profile, action: :update_tax_profile
    define :list, action: :read
    define :list_for_account_cleanup, action: :for_account_cleanup, args: [:user_id]
    define :detach, action: :detach
    define :destroy, action: :destroy
  end

  actions do
    defaults [:read]

    destroy :destroy do
      description "Remove the membership and disconnect its cached LiveView actors."
    end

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

    update :update_role do
      description "Update the member's organization role."
      primary? true
      accept [:role]

      # A detached membership has no account whose role could change.
      change filter(expr(not is_nil(user_id)))
    end

    update :update_profile do
      description "Update the member's profile details."
      require_atomic? false

      accept [
        :name,
        :phone,
        :slack_url,
        :bank_account_number,
        :birthday,
        :birthday_visibility,
        :correspondence_address,
        :residence_address
      ]

      argument :is_same_correspondence_address, :boolean

      validate present(:name), where: [changing(:name)]

      # Applied while the changeset is built (the builtin `update_change` runs in
      # `before_action`), so the validation below sees the number with its `PL` prefix.
      change fn changeset, _context ->
               Ash.Changeset.update_change(changeset, :bank_account_number, fn
                 nil -> nil
                 value -> ValidateIban.with_polish_prefix(value)
               end)
             end,
             where: [changing(:bank_account_number)]

      validate ValidateIban, where: [changing(:bank_account_number)]

      change set_attribute(:correspondence_address, nil),
        where: [argument_equals(:is_same_correspondence_address, true)]
    end

    update :update_tax_profile do
      description "Replace current payout forecast assumptions; missing fields remain unconfirmed."
      accept [:tax_profile]
    end

    update :update_avatar do
      description "Replace the member's avatar blob and clean up the previous one."
      accept [:avatar_blob_id]
      require_atomic? false

      validate Firmowid.Blobs.Validations.ReadableBlob
      # Says nothing about a file the actor may not read.
      validate Firmowid.Blobs.Validations.NotDocumentBlob, only_when_valid?: true

      change Firmowid.Core.Changes.CleanupOldAvatarBlob
      change Firmowid.Core.Changes.GenerateAvatarVariants
    end

    update :archive do
      description "Archive the member, cut their account's sessions and revoke the organization's pending invites."
      accept []
      require_atomic? false
      argument :by_plan?, :boolean, default: false
      validate Firmowid.Core.Validations.NotSelfArchive

      # Only an active member is archived: the stored row must still be active, so
      # re-archiving an old membership cannot cut the sessions the account has in
      # the organization it works in now.
      change filter(expr(is_nil(archived_at)))
      change set_attribute(:archived_at, &Date.utc_today/0)

      change set_attribute(:suspended_by_plan_at, &DateTime.utc_now/0),
        where: [argument_equals(:by_plan?, true)]

      change set_attribute(:suspended_by_plan_at, nil), where: argument_equals(:by_plan?, false)

      change after_action(fn _changeset, member, context ->
               opts = Ash.Context.to_opts(context)

               with {:ok, user} <- Core.get_user(member.user_id, opts),
                    {:ok, _user} <- Core.leave_organization(user, member.organization_id, opts),
                    :ok <- Core.revoke_pending_invites(opts) do
                 {:ok, member}
               end
             end)
    end

    update :unarchive do
      description "Restore an archived member, making it one of their account's active members."
      accept []
      require_atomic? false
      argument :by_plan?, :boolean, default: false

      # A detached membership has no account to restore.
      change filter(expr(not is_nil(user_id)))
      change filter(expr(not is_nil(archived_at)))

      change filter(expr(not is_nil(suspended_by_plan_at))),
        where: argument_equals(:by_plan?, true)

      change set_attribute(:archived_at, nil)
      change set_attribute(:suspended_by_plan_at, nil)
    end

    update :detach do
      description "Detach the membership from a deleted account, archiving it while keeping every record."
      accept []
      require_atomic? false
      multitenancy :bypass

      change set_attribute(:user_id, nil)

      # Archive a membership that is still active; an already archived one keeps its
      # date, which says when it ended.
      change fn changeset, _context ->
        if is_nil(Ash.Changeset.get_attribute(changeset, :archived_at)) do
          Ash.Changeset.force_change_attribute(changeset, :archived_at, LocalDate.today())
        else
          changeset
        end
      end
    end
  end

  policies do
    bypass [{SystemActorRole, roles: [:avatar_cleanup]}, action(:read)] do
      authorize_if expr(avatar_blob_id == ^actor(:blob_id))
    end

    bypass [{SystemActorRole, roles: [:organization_owner_setup]}, action(:create)] do
      authorize_if changing_attributes(user_id: [to: actor(:user_id)])
    end

    bypass [{SystemActorRole, roles: [:actor_member_loader]}, action(:active)] do
      authorize_if expr(user_id == ^actor(:user_id))
    end

    bypass [{SystemActorRole, roles: [:organization_cleanup]}, action([:read, :destroy])] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    # The deleted account detaches the memberships it keeps outside the organizations
    # it owns; its cleanup scope names that account.
    bypass [
      {SystemActorRole, roles: [:account_cleanup]},
      action([:read, :for_account_cleanup, :detach])
    ] do
      authorize_if expr(user_id == ^actor(:user_id))
    end

    # The members of the reader's organization, for the team presence.
    bypass [{SystemActorRole, roles: [:presence_reader]}, action(:read)] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    policy action(:read) do
      authorize_if expr(user_id == ^actor(:id))
      authorize_if OrganizationAdmin
      authorize_if actor_attribute_equals(:system_role, :superuser)

      authorize_if {SystemActorRole,
                    roles: [
                      :analysis_reader,
                      :tax_forecaster,
                      :ksef_digest,
                      :billing_snapshotter,
                      :plan_limits,
                      :leave_notifier,
                      :delegation_notifier,
                      :hours_record_change_notifier,
                      :document_blob_processor,
                      :employment_contract_notifier,
                      :welcome_mailer
                    ]}
    end

    policy action(:update_role) do
      forbid_if expr(organization.owner_id == user_id)
      forbid_if expr(user_id == ^actor(:id))
      authorize_if OrganizationAdmin
    end

    policy action(:update_profile) do
      authorize_if expr(id == ^actor([:member, :id]))
      authorize_if OrganizationAdmin
      authorize_if {SystemActorRole, roles: [:document_blob_processor]}
    end

    policy action(:update_tax_profile) do
      authorize_if expr(id == ^actor([:member, :id]))
      authorize_if OrganizationAdmin
    end

    policy action(:update_avatar) do
      authorize_if expr(id == ^actor([:member, :id]))
    end

    policy action([:archive, :unarchive]) do
      forbid_if expr(organization.owner_id == user_id)
      authorize_if OrganizationAdmin
      authorize_if expr(^actor(:role) == :plan_limits and organization_id == ^actor(:org_id))
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :role, :atom,
      public?: true,
      allow_nil?: false,
      constraints: [one_of: UserRole.roles()],
      default: :employee

    attribute :archived_at, :date, public?: true

    attribute :suspended_by_plan_at, :utc_datetime_usec,
      public?: true,
      description: "When the plan limit archived the member; a higher plan restores them."

    attribute :name, :string, public?: true
    attribute :avatar_blob_id, :uuid, public?: true

    attribute :phone, :string, public?: true
    attribute :slack_url, :string, public?: true
    attribute :bank_account_number, :string, public?: true
    attribute :birthday, :date, public?: false
    attribute :tax_profile, Firmowid.Core.Member.Types.TaxProfile, public?: true

    attribute :birthday_visibility, :atom,
      public?: true,
      allow_nil?: false,
      default: :not_shared,
      constraints: [one_of: [:not_shared, :day_with_month, :full_date]]

    attribute :correspondence_address, :string, public?: true
    attribute :residence_address, :string, public?: true

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :user, Firmowid.Core.User do
      public? true
      allow_nil? true
      attribute_writable? true
    end

    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :avatar_blob, Firmowid.Blobs.Blob do
      allow_nil? true
      attribute_writable? true
      define_attribute? false
      source_attribute :avatar_blob_id
    end

    many_to_many :projects, Firmowid.Timetracker.Project do
      through Firmowid.Timetracker.ProjectUser
      source_attribute_on_join_resource :member_id
      destination_attribute_on_join_resource :project_id
    end

    has_many :leave_requests, Firmowid.Timetracker.LeaveRequest
    has_many :delegations, Firmowid.Delegations.Delegation
  end

  calculations do
    calculate :display_name,
              :string,
              expr(if(is_nil(name) or name == "", do: user.email, else: name)) do
      public? true
    end

    calculate :accepted_leave_days_for_year,
              :integer,
              {AcceptedLeaveDaysForYear, []} do
      public? true
      argument :year, :integer, allow_nil?: false
    end

    calculate :shared_birthday, :map, SharedBirthday do
      public? true
    end
  end

  identities do
    identity :unique_user, [:user_id]
  end
end
