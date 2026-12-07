defmodule Firmowid.Invoicing.FactoringAgreement do
  @moduledoc """
  The organization's factoring agreement: its sales invoices' receivables are assigned to a factor.

  At most one per organization. While it is in place, each new invoice of a buyer it covers (all
  buyers or the chosen ones) names the factor as a third party (FA(3) `Podmiot3` role 1) with the
  factor's account the buyer pays to (`RachunekBankowyFaktora`), and starts with the cession note
  in its invoice note (`Changes.ApplyFactoring`). Invoices already issued keep what they state.
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.FactoringAgreementBuyer
  alias Firmowid.Invoicing.Validations.ValidateOwnCounterparties
  alias Firmowid.Invoicing.Validations.ValidateSellerAccountForTransfer
  alias Firmowid.Resource

  require Resource

  @fields [:factor_id, :account_number, :account_swift, :bank_name, :applies_to, :cession_note]

  postgres do
    table "factoring_agreements"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      reference :factor, on_delete: :delete
    end
  end

  code_interface do
    define :read, action: :read
    define :current, action: :current, not_found_error?: false
  end

  actions do
    defaults [:read, :destroy]

    read :current do
      description "The organization's factoring agreement, or nothing when it has none."
      get? true
    end

    create :create do
      description "Put a factoring agreement in place for the organization's new invoices."
      primary? true
      accept @fields

      argument :buyer_ids, {:array, :uuid_v7},
        default: [],
        description: "The counterparties whose invoices the agreement covers, when it applies to chosen buyers."

      change manage_relationship(:buyer_ids, :buyers, type: :append_and_remove)
    end

    update :update do
      description "Change the organization's factoring agreement; invoices already issued keep theirs."
      primary? true
      require_atomic? false
      accept @fields

      argument :buyer_ids, {:array, :uuid_v7},
        description: "The counterparties whose invoices the agreement covers; null keeps them."

      change manage_relationship(:buyer_ids, :buyers, type: :append_and_remove)
    end
  end

  policies do
    bypass {ActorRole, role: :admin} do
      authorize_if always()
    end

    # The invoices of everyone who issues them apply the agreement.
    policy action_type(:read) do
      authorize_if {AtLeastRole, role: :invoicing}
      authorize_if {ActorRole, role: :sales_invoicing}
      authorize_if {SystemActorRole, roles: [:sales_invoice_processor]}
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if {AtLeastRole, role: :accountant}
    end
  end

  validations do
    validate {ValidateSellerAccountForTransfer, seller_account_field: :account_number, optional?: true} do
      on [:create, :update]
    end

    validate {ValidateOwnCounterparties, fields: [:factor_id]} do
      on [:create, :update]
    end

    # KSeF takes the code only in capitals (FA(3) `SWIFT`).
    validate match(:account_swift, ~r/^[A-Z]{6}[A-Z0-9]{2}([A-Z0-9]{3})?$/) do
      on [:create, :update]
      where present(:account_swift)
      message gettext_noop("Enter the SWIFT code as 8 or 11 capital letters and digits.")
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :account_number, :string,
      allow_nil?: false,
      public?: true,
      description: "The factor's account the buyers pay to."

    attribute :account_swift, :string, public?: true
    attribute :bank_name, :string, public?: true, constraints: [max_length: 256]

    attribute :applies_to, :atom,
      allow_nil?: false,
      public?: true,
      default: :all_buyers,
      constraints: [one_of: [:all_buyers, :selected_buyers]]

    attribute :cession_note, :string,
      public?: true,
      constraints: [max_length: 3500],
      description: "The text new invoices' notes start with, telling the buyer about the assignment."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :factor, Counterparty do
      allow_nil? false
      public? true
      attribute_writable? true
    end

    many_to_many :buyers, Counterparty do
      public? true
      through FactoringAgreementBuyer
      source_attribute_on_join_resource :factoring_agreement_id
      destination_attribute_on_join_resource :buyer_id
    end
  end

  identities do
    identity :one_per_organization, [:organization_id],
      message: gettext_noop("The organization already has a factoring agreement.")
  end
end
