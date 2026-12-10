defmodule Firmowid.Timetracker.DayWorkplace do
  @moduledoc """
  Where a member works on a day, in the office or remotely, marked by the
  member without tracking time. The team presence shows it while the member
  has no running session; it is not a work session and counts no hours.
  One per member and day. Scoped by `organization_id` (attribute multitenancy).
  """
  use Ash.Resource,
    simple_notifiers: [Firmowid.Core.Notifiers.InboxChanged],
    domain: Firmowid.Timetracker,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.CreatingForActorMember
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Resource

  require Resource

  postgres do
    table "day_workplaces"
    repo Firmowid.Repo

    references do
      reference :member, on_delete: :delete
      reference :organization, on_delete: :delete
    end
  end

  code_interface do
    define :read
    define :mark, args: [:date, :is_remote]
    define :list, args: [:date]
    define :get_current, action: :current, args: [:date], get?: true, not_found_error?: false
  end

  actions do
    defaults [:read]

    create :mark do
      description "Mark where the acting member works on `date`, replacing an earlier mark of that day."
      accept [:date, :is_remote]
      upsert? true
      upsert_identity :unique_member_date
      upsert_fields [:is_remote, :updated_at]

      change set_attribute(:member_id, actor([:member, :id]))
    end

    read :list do
      description "The marks of `date`."
      argument :date, :date, allow_nil?: false
      filter expr(date == ^arg(:date))
    end

    read :current do
      description "The acting member's mark of `date`, if any."
      argument :date, :date, allow_nil?: false
      filter expr(date == ^arg(:date) and member_id == ^actor([:member, :id]))
    end
  end

  policies do
    # Who works where, for the team presence every member sees.
    bypass [{SystemActorRole, roles: [:presence_reader]}, action(:list)] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    policy action(:mark) do
      forbid_unless {AtLeastRole, role: :employee}
      authorize_if CreatingForActorMember
    end

    policy action_type(:read) do
      authorize_if expr(member_id == ^actor([:member, :id]))
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :date, :date, public?: true, allow_nil?: false
    attribute :is_remote, :boolean, public?: true, allow_nil?: false

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :member, Firmowid.Core.Member do
      allow_nil? false
      attribute_writable? true
    end

    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end
  end

  identities do
    identity :unique_member_date, [:member_id, :date]
  end
end
