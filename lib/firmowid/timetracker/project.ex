defmodule Firmowid.Timetracker.Project do
  @moduledoc """
  A project that members are assigned to and log sessions against.

  Attribute multitenancy via `organization_id`. Write actions include `create`
  (with automatic TagDefinition creation), `update` (with tag name sync),
  `archive`, `unarchive`, and `destroy` (refused while sessions exist; with tag cleanup).

  Read actions: `:get` (single project by ID, loads members + counterparty) and
  `:list` (flexible listing with optional filters — archive, activity period,
  user membership, ParadeDB search, ID set, tag definition).
  """
  use Ash.Resource,
    domain: Firmowid.Timetracker,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshJsonApi.Resource]

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Core.Actions.EditListedFields
  alias Firmowid.Resource
  alias Firmowid.Timetracker.Changes.CleanupProjectTag
  alias Firmowid.Timetracker.Changes.CreateProjectTag
  alias Firmowid.Timetracker.Changes.SyncProjectTagName
  alias Firmowid.Timetracker.ProjectUser
  alias Firmowid.Timetracker.Session
  alias Firmowid.Timetracker.Validations.NoSessions

  require Resource

  postgres do
    table "projects"
    repo Firmowid.Repo
  end

  json_api do
    type "project"
    default_fields([:name])
  end

  code_interface do
    define :read, action: :read
    define :get, get_by: [:id]
    define :list
    define :create
    define :update
    define :edit, args: [:changes]
    define :add_members, args: [:member_ids]
    define :remove_members, args: [:member_ids]
    define :archive
    define :suspend_by_plan
    define :unarchive
    define :destroy
    define :link_tag, action: :link_tag
  end

  actions do
    defaults [:read]

    read :get do
      description "Get a single project by ID with members and counterparty preloaded."
      get? true

      prepare build(load: [members: :user, counterparty: [:display_label]])
    end

    read :list do
      description """
      Flexible project listing with optional filters.
      Duration aggregation, counterparty loading, sorting at callsite.
      """

      argument :member_id, :uuid
      argument :tag_definition_id, :uuid
      argument :search, :string

      argument :status, :atom do
        constraints one_of: [:active, :archived]
      end

      argument :ids, {:array, :uuid}

      argument :active_from, :date do
        description "Only projects not archived before this date."
      end

      argument :active_to, :date do
        description "Only projects created or with logged work on or before this date."
      end

      prepare build(filter: expr(exists(project_users, member_id == ^arg(:member_id)))) do
        where present(:member_id)
      end

      prepare build(filter: expr(tag_definition_id == ^arg(:tag_definition_id))) do
        where present(:tag_definition_id)
      end

      prepare build(filter: expr(is_nil(archived_at))) do
        where argument_equals(:status, :active)
      end

      prepare build(filter: expr(not is_nil(archived_at))) do
        where argument_equals(:status, :archived)
      end

      prepare build(filter: expr(id in ^arg(:ids))) do
        where present(:ids)
      end

      prepare build(filter: expr(is_nil(archived_at) or archived_at >= ^arg(:active_from))) do
        where present(:active_from)
      end

      prepare build(
                filter:
                  expr(
                    type(inserted_at, :date) <= ^arg(:active_to) or
                      type(first_session_at, :date) <= ^arg(:active_to)
                  )
              ) do
        where present(:active_to)
      end

      prepare {Firmowid.Preparations.ParadeDBSearch, columns: ~w(name)a, argument: :search}
    end

    read :list_current_user do
      description "List projects assigned to the authenticated user."

      argument :status, :atom do
        description "Filter by status: active or archived. Omit to list all projects."
        constraints one_of: [:active, :archived]
      end

      prepare build(filter: expr(exists(project_users, member_id == ^actor([:member, :id]))))

      prepare build(filter: expr(is_nil(archived_at))) do
        where argument_equals(:status, :active)
      end

      prepare build(filter: expr(not is_nil(archived_at))) do
        where argument_equals(:status, :archived)
      end
    end

    create :create do
      description "Create a project with automatic TagDefinition creation for analysis tagging."

      accept [:name, :counterparty_id]
      argument :member_ids, {:array, :uuid}, allow_nil?: true

      change manage_relationship(:member_ids, :members, type: :append_and_remove)
      change CreateProjectTag
    end

    update :update do
      description "Update project attributes and sync the associated tag definition name."
      primary? true
      accept [:name, :counterparty_id]
      argument :member_ids, {:array, :uuid}, allow_nil?: true
      require_atomic? false

      change manage_relationship(:member_ids, :members, type: :append_and_remove)
      change SyncProjectTagName, where: [changing(:name)]
    end

    update :edit do
      description "Change the listed fields of a project and leave the others."
      accept []
      require_atomic? false

      argument :changes, {:array, :map} do
        allow_nil? false

        description "One entry per field that changes: its new value as text, or null to clear it."

        constraints min_length: 1,
                    items: [
                      fields: [
                        field: [
                          type: :atom,
                          constraints: [one_of: [:name, :counterparty_id]],
                          allow_nil?: false
                        ],
                        value: [type: :string]
                      ]
                    ]
      end

      manual EditListedFields
    end

    update :add_members do
      description "Assign more members to a project and leave those already assigned."
      accept []
      require_atomic? false

      argument :member_ids, {:array, :uuid},
        allow_nil?: false,
        constraints: [min_length: 1]

      change manage_relationship(:member_ids, :members, type: :append)
    end

    update :remove_members do
      description "Unassign the given members from a project and leave the others."
      accept []
      require_atomic? false

      argument :member_ids, {:array, :uuid},
        allow_nil?: false,
        constraints: [min_length: 1]

      # A member who is not assigned is already in the wanted state.
      change manage_relationship(:member_ids, :members, type: :remove, on_no_match: :ignore)
    end

    update :archive do
      description "Archive a project by setting archived_at to today."
      accept []
      require_atomic? false

      change set_attribute(:archived_at, &Date.utc_today/0)
    end

    update :suspend_by_plan do
      description "Archive a project over the plan's limit, so a higher plan brings it back."
      accept []
      require_atomic? false

      change set_attribute(:archived_at, &Date.utc_today/0)
      change set_attribute(:suspended_by_plan_at, &DateTime.utc_now/0)
    end

    update :unarchive do
      description "Unarchive a project by clearing archived_at."
      accept []
      require_atomic? false

      change set_attribute(:archived_at, nil)
      change set_attribute(:suspended_by_plan_at, nil)
    end

    update :link_tag do
      description "Internal action to link a tag definition to a project after creation."
      accept [:tag_definition_id]
      require_atomic? false
    end

    destroy :destroy do
      description "Delete a project without recorded time and clean up its orphaned tag definition."
      primary? true
      require_atomic? false
      validate NoSessions
      change CleanupProjectTag
    end
  end

  policies do
    bypass [
      {SystemActorRole, roles: [:organization_cleanup]},
      action([:list, :destroy])
    ] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    bypass [
      {SystemActorRole, roles: [:project_tag_manager]},
      action([:list, :link_tag])
    ] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    # The category review names the projects pinned salaries are split between.
    bypass [{SystemActorRole, roles: [:analysis_classifier]}, action(:list)] do
      authorize_if always()
    end

    # Billing counts the active projects against the plan limit.
    bypass [{SystemActorRole, roles: [:billing_snapshotter]}, action(:list)] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    # Keeping an organization within its plan archives and restores projects.
    bypass [
      {SystemActorRole, roles: [:plan_limits]},
      action([:list, :suspend_by_plan, :unarchive])
    ] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    # System actors have no access to employee timetracking data
    policy Firmowid.Checks.IsSystemActor do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {Firmowid.Checks.AtLeastRole, role: :invoicing}
      authorize_if expr(exists(project_users, member_id == ^actor([:member, :id])))
      authorize_if accessing_from(Session, :project)
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if {ActorRole, role: :admin}
    end
  end

  changes do
    change fn changeset, _context ->
             Ash.Changeset.manage_relationship(
               changeset,
               :counterparty,
               Ash.Changeset.get_attribute(changeset, :counterparty_id),
               type: :append_and_remove
             )
           end,
           on: [:create, :update],
           where: [changing(:counterparty_id)]
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :name, :string do
      public? true
      allow_nil? false
      constraints min_length: 2, max_length: 100
    end

    attribute :archived_at, :date, public?: true

    attribute :suspended_by_plan_at, :utc_datetime_usec,
      public?: true,
      description: "When the plan limit archived the project; a higher plan restores it."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :counterparty, Firmowid.Invoicing.Counterparty do
      allow_nil? true
      attribute_writable? true
    end

    belongs_to :tag_definition, Firmowid.Analysis.TagDefinition do
      allow_nil? true
      attribute_writable? true
    end

    has_many :sessions, Session
    has_many :project_users, ProjectUser

    many_to_many :members, Firmowid.Core.Member do
      through ProjectUser
      source_attribute_on_join_resource :project_id
      destination_attribute_on_join_resource :member_id
    end
  end

  aggregates do
    min :first_session_at, :sessions, :start_datetime do
      description "Start of the earliest logged session; work may predate the project record."
      # Only the date leaves the aggregate, so employees' sessions stay private.
      authorize? false
    end
  end

  identities do
    identity :unique_name_per_org, [:name, :organization_id],
      pre_check?: true,
      message: "has already been taken"
  end
end
