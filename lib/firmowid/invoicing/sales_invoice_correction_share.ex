defmodule Firmowid.Invoicing.SalesInvoiceCorrectionShare do
  @moduledoc """
  A share of a collective correction (`art. 106j ust. 3`) that applies to one corrected invoice.

  FA(3) lets a correction of several invoices state its amounts only as differences per VAT
  rate group, without saying which invoice each difference belongs to. Firmowid keeps such a
  correction as one KOR row and splits its differences across the corrected invoices, storing
  each invoice's part here. `net`, `vat` and `gross` are in the documents' currency.
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Resource

  require Resource

  postgres do
    table "sales_invoice_correction_shares"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      reference :correction, match_tenant?: true, on_delete: :delete
      reference :sales_invoice, match_tenant?: true, on_delete: :delete
    end

    custom_indexes do
      index [:sales_invoice_id]
    end
  end

  code_interface do
    define :read, action: :read
    define :create, action: :create
  end

  actions do
    defaults [:read]

    create :create do
      description "Record one invoice's share of a collective correction."
      primary? true
      accept [:correction_id, :sales_invoice_id, :net, :vat, :gross]
    end
  end

  policies do
    policy action_type(:create) do
      authorize_if {Firmowid.Checks.SystemActorRole, roles: [:sales_invoice_processor]}
    end

    policy accessing_from(SalesInvoice, :collective_correction_shares) do
      authorize_if always()
    end

    policy accessing_from(SalesInvoice, :given_correction_shares) do
      authorize_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :net, :decimal, allow_nil?: false, public?: true
    attribute :vat, :decimal, allow_nil?: false, public?: true
    attribute :gross, :decimal, allow_nil?: false, public?: true

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    # The collective correction whose differences this share divides.
    belongs_to :correction, SalesInvoice do
      allow_nil? false
      attribute_writable? true
    end

    # The invoice this share reduces or increases.
    belongs_to :sales_invoice, SalesInvoice do
      allow_nil? false
      attribute_writable? true
    end
  end

  identities do
    identity :correction_per_invoice, [:correction_id, :sales_invoice_id]
  end
end
