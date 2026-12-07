defmodule Firmowid.Invoicing.FactoringAgreementBuyer do
  @moduledoc "A buyer whose invoices a factoring agreement covers, when it applies to chosen buyers."
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Invoicing.FactoringAgreement
  alias Firmowid.Resource

  require Resource

  postgres do
    table "factoring_agreement_buyers"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      reference :factoring_agreement, on_delete: :delete
      reference :buyer, on_delete: :delete
    end
  end

  code_interface do
    define :read, action: :read
    define :create, action: :create
    define :destroy, action: :destroy
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      description "Add a buyer to the factoring agreement."
      primary? true
      accept [:factoring_agreement_id, :buyer_id]
    end
  end

  policies do
    # Read, created and removed only through the agreement's `buyers`.
    policy always() do
      authorize_if accessing_from(FactoringAgreement, :buyers)
      authorize_if accessing_from(FactoringAgreement, :buyers_join_assoc)
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id
    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :factoring_agreement, FactoringAgreement do
      allow_nil? false
      attribute_writable? true
    end

    belongs_to :buyer, Firmowid.Invoicing.Counterparty do
      allow_nil? false
      attribute_writable? true
    end
  end

  identities do
    identity :unique_buyer, [:factoring_agreement_id, :buyer_id]
  end
end
