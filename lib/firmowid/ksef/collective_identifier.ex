defmodule Firmowid.Ksef.CollectiveIdentifier do
  @moduledoc """
  The invoices KSeF listed under a collective identifier, which a payer creates to pay several
  invoices with one transfer.

  KSeF neither changes nor deletes an identifier, so its answer is kept for good and asked for once
  (`Firmowid.Ksef.fetch_collective_identifier/2`). `invoices` are the items of the answer as KSeF
  returned them: a `ksefNumber` and, when the payer stated it, a `payment` amount.
  """
  use Ash.Resource,
    domain: Firmowid.Ksef,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.IsSystemActor
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Resource

  require Resource

  postgres do
    table "ksef_collective_identifiers"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :store do
      description "Keep KSeF's answer about a collective identifier."
      accept [:number, :invoices]
      upsert? true
      upsert_identity :unique_number
      upsert_fields [:invoices, :updated_at]
    end
  end

  policies do
    # Asking KSeF is a part of matching transfers to invoices.
    bypass {SystemActorRole, roles: [:invoice_matcher]} do
      authorize_if always()
    end

    policy IsSystemActor do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AtLeastRole, role: :invoicing}
    end

    policy action_type(:create) do
      forbid_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :number, :string, allow_nil?: false
    attribute :invoices, {:array, :map}, allow_nil?: false

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end
  end

  identities do
    identity :unique_number, [:organization_id, :number]
  end
end
