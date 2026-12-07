defmodule Firmowid.Invoicing.SalesInvoiceThirdParty do
  @moduledoc """
  A third party of a sales invoice (FA(3) `Podmiot3`), as the invoice states it.

  A snapshot like the buyer's fields: it keeps the data the invoice was issued with, also when the
  counterparty it came from changes later. Saved and replaced only through the invoice's actions,
  so it is frozen with the invoice. A party with a NIP or an internal ID (IDWew) gets access to the
  invoice in KSeF.
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.ThirdPartyRole
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.Resource

  require Resource

  postgres do
    table "sales_invoice_third_parties"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      reference :sales_invoice, on_delete: :delete
      reference :counterparty, on_delete: :nilify
    end

    custom_indexes do
      index [:sales_invoice_id]
      index [:counterparty_id]
    end
  end

  code_interface do
    define :read, action: :read
    define :create, action: :create
    define :update, action: :update
    define :destroy, action: :destroy
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      description "Add a third party to a sales invoice."
      primary? true
      accept [:index | ThirdPartyInput.fields()]
    end

    update :update do
      description "Change a third party of a sales invoice."
      primary? true
      accept [:index | ThirdPartyInput.fields()]
    end
  end

  policies do
    policy accessing_from(SalesInvoice, :third_parties) do
      authorize_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :index, :integer, allow_nil?: false, public?: true
    attribute :role, ThirdPartyRole, allow_nil?: false, public?: true
    attribute :role_description, :string, public?: true, constraints: [max_length: 256]
    attribute :share, :decimal, public?: true

    attribute :type, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:company, :individual]],
      default: :company

    attribute :tax_id, :string, public?: true
    attribute :internal_id, :string, public?: true
    attribute :country, :string, public?: true
    attribute :full_name, :string, public?: true
    attribute :given_name, :string, public?: true
    attribute :surname, :string, public?: true
    attribute :address, :string, public?: true
    attribute :mail_address, :string, public?: true
    attribute :mail_country, :string, public?: true
    attribute :email, :string, public?: true
    attribute :phone, :string, public?: true
    attribute :customer_number, :string, public?: true, constraints: [max_length: 256]
    attribute :send_email, :boolean, allow_nil?: false, public?: true, default: false

    # The factor's account the buyer pays to (FA(3) RachunekBankowyFaktora), as an imported invoice
    # states it; Firmowid issues no invoice naming a factor.
    attribute :account_number, :string, public?: true
    attribute :account_swift, :string, public?: true
    attribute :bank_name, :string, public?: true, constraints: [max_length: 256]

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :sales_invoice, SalesInvoice do
      allow_nil? false
    end

    # The counterparty the party came from; nil when it was typed in or the counterparty is gone.
    belongs_to :counterparty, Firmowid.Invoicing.Counterparty do
      allow_nil? true
      public? true
      attribute_writable? true
    end
  end
end
