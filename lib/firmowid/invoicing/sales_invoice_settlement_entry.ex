defmodule Firmowid.Invoicing.SalesInvoiceSettlementEntry do
  @moduledoc """
  A charge or deduction settled on a sales invoice (FA(3) `Rozliczenie`).

  A charge (`Obciazenia`) adds to the invoice's gross total and a deduction (`Odliczenia`)
  subtracts from it, for example an advance already paid. They change only what the buyer pays,
  never the invoice's net, VAT or gross amounts. A deduction may name the advance invoice it
  settles.
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Resource

  require Resource

  postgres do
    table "sales_invoice_settlement_entries"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      reference :sales_invoice, match_tenant?: true, on_delete: :delete
      # The advance a deduction settles outlives it: deleting one never trips over the other.
      reference :advance_invoice, match_tenant?: true, on_delete: {:nilify, [:advance_invoice_id]}
    end

    custom_indexes do
      index [:sales_invoice_id, :kind]
    end
  end

  code_interface do
    define :read, action: :read
    define :create, action: :create
    define :update, action: :update
    define :match_document, action: :match_document
    define :destroy, action: :destroy
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      description "Add a charge or deduction to a sales invoice."
      primary? true
      accept [:index, :kind, :amount, :reason, :advance_invoice_id]
    end

    update :update do
      description "Change a charge or deduction of a sales invoice."
      primary? true
      accept [:index, :kind, :amount, :reason]
    end

    update :match_document do
      description "Change a deduction to leave the amount due an imported document states."
      accept [:amount]
    end
  end

  policies do
    policy accessing_from(SalesInvoice, :settlement_entries) do
      authorize_if always()
    end

    policy action(:match_document) do
      authorize_if {Firmowid.Checks.SystemActorRole, roles: [:sales_invoice_processor]}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :index, :integer, allow_nil?: false, public?: true

    attribute :kind, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:charge, :deduction]]

    # FA(3) amounts carry at most two decimal places.
    attribute :amount, :decimal, allow_nil?: false, public?: true, constraints: [greater_than: 0]
    attribute :reason, :string, allow_nil?: false, public?: true, constraints: [max_length: 256]

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :sales_invoice, SalesInvoice do
      allow_nil? false
    end

    belongs_to :advance_invoice, SalesInvoice do
      public? true
      allow_nil? true
    end
  end
end
