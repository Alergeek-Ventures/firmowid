defmodule Firmowid.Billing.Snapshot do
  @moduledoc """
  Monthly frozen usage facts for organization billing.
  """

  use Ash.Resource,
    domain: Firmowid.Billing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.IsSystemActor
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Resource

  require Resource

  postgres do
    table "billing_snapshots"
    repo Firmowid.Repo
  end

  code_interface do
    define :destroy, action: :destroy
    define :list, action: :list
  end

  actions do
    defaults [:read]

    destroy :destroy do
      description "Delete a billing snapshot."
      primary? true
    end

    read :list do
      description "List billing snapshots, optionally restricted to a month range."
      argument :month, :date
      argument :start_month, :date
      argument :end_month, :date

      prepare build(filter: expr(month == ^arg(:month))) do
        where present(:month)
      end

      prepare build(filter: expr(month >= ^arg(:start_month))) do
        where present(:start_month)
      end

      prepare build(filter: expr(month <= ^arg(:end_month))) do
        where present(:end_month)
      end
    end

    read :by_month do
      description "Fetch the billing snapshot for a specific month."
      get? true
      argument :month, :date, allow_nil?: false
      filter expr(month == ^arg(:month))
    end

    read :read_global do
      description "List billing snapshots across organizations for background jobs."
      multitenancy :allow_global

      pagination do
        required? false
        keyset? true
      end
    end

    create :create do
      description "Create a frozen monthly billing snapshot."

      accept [
        :month,
        :billing_plan,
        :manual_external_invoices_count,
        :synced_bank_accounts_count,
        :synced_bank_institutions_count,
        :active_non_owner_users_count,
        :active_accountants_count,
        :active_projects_count,
        :frozen_at
      ]
    end
  end

  policies do
    bypass [
      {SystemActorRole, roles: [:organization_cleanup]},
      action([:read, :list, :destroy])
    ] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    bypass {SystemActorRole, roles: [:billing_snapshotter]} do
      authorize_if action_type([:read, :create])
    end

    policy IsSystemActor do
      forbid_if always()
    end

    policy action(:read_global) do
      authorize_if actor_attribute_equals(:system_role, :superuser)
    end

    policy action([:read, :list, :by_month]) do
      authorize_if {ActorRole, role: :admin}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :month, :date, public?: true, allow_nil?: false

    attribute :billing_plan, :atom,
      public?: true,
      allow_nil?: false,
      default: :przedsiebiorca,
      constraints: [one_of: PlanCatalog.plans()]

    attribute :manual_external_invoices_count, :integer,
      public?: true,
      allow_nil?: false,
      default: 0,
      constraints: [min: 0]

    attribute :synced_bank_accounts_count, :integer,
      public?: true,
      allow_nil?: false,
      default: 0,
      constraints: [min: 0]

    attribute :synced_bank_institutions_count, :integer,
      public?: true,
      description:
        "Banks with a synchronized account at freeze time, which the plans limit; nil for months frozen before they were counted.",
      constraints: [min: 0]

    attribute :active_non_owner_users_count, :integer,
      public?: true,
      allow_nil?: false,
      default: 0,
      constraints: [min: 0]

    attribute :active_accountants_count, :integer,
      public?: true,
      description:
        "Those of active_non_owner_users_count with the accountant role at freeze time; nil for months frozen before they were counted.",
      constraints: [min: 0]

    attribute :active_projects_count, :integer,
      public?: true,
      description: "Projects not archived at freeze time; nil for months frozen before they were counted.",
      constraints: [min: 0]

    attribute :frozen_at, :utc_datetime_usec, public?: true, allow_nil?: false

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end
  end

  identities do
    identity :unique_month_per_organization, [:organization_id, :month]
  end
end
