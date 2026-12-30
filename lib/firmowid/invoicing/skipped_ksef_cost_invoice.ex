defmodule Firmowid.Invoicing.SkippedKsefCostInvoice do
  @moduledoc """
  A cost invoice stored in KSeF that a fetch has not saved yet.

  A fetch starts after the newest saved invoice, so it would pass over an older one it failed to
  save. The fetch worker records every new invoice of a package before saving any and removes the
  records of the saved ones at the end, so a crash leaves them behind too. The next fetch starts
  no later than the oldest record. `reason` is the technical cause, for engineers; the organization
  does not see these records.
  """

  use Ash.Resource,
    otp_app: :firmowid,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Resource

  require Resource

  postgres do
    table "skipped_ksef_cost_invoices"
    repo Firmowid.Repo
  end

  code_interface do
    define :read, action: :read
    define :destroy, action: :destroy
  end

  actions do
    defaults [:read, :destroy]

    create :record do
      description "Record a KSeF cost invoice a fetch failed to save, or update its reason."
      accept [:ksef_number, :reason, :ksef_permanent_storage_date]

      upsert? true
      upsert_identity :unique_ksef_number
    end
  end

  policies do
    bypass {SystemActorRole, roles: [:ksef_session]} do
      authorize_if action([:read, :record, :destroy])
    end

    bypass [
      {SystemActorRole, roles: [:organization_cleanup]},
      action([:read, :destroy])
    ] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    policy always() do
      forbid_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :ksef_number, :string, allow_nil?: false, public?: true
    attribute :reason, :string, allow_nil?: false, public?: true
    attribute :ksef_permanent_storage_date, :naive_datetime, allow_nil?: false, public?: true

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end
  end

  identities do
    identity :unique_ksef_number, [:organization_id, :ksef_number]
  end
end
