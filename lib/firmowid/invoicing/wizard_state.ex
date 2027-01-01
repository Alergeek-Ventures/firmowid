# credo:disable-for-this-file AshCredo.Check.Refactor.LargeResource
# credo:disable-for-this-file ExDNA.Credo
# Wizard step actions intentionally repeat field lists/validations per step, which also makes the
# resource long; extracting this would require broader action DSL redesign across WizardState and
# related changes/validations.
defmodule Firmowid.Invoicing.WizardState do
  @moduledoc """
  Browser invoice wizard state, distinct from saved drafts; actions describe each step.

  Stored in Postgres, so a wizard survives deploys and restarts. When its structure changes
  incompatibly, the migration may simply delete the states. Deleting the organization deletes its
  states, and `Firmowid.Invoicing.Workers.ExpungeAbandonedWizardStatesWorker` deletes the ones
  nobody has touched for 30 days.

  ## Items relationship

  Items in `WizardState.Item` enable Ash aggregates (sum net_value, vat_value, gross_value) and calculations.
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  use Gettext, backend: Firmowid.Gettext

  alias AshMoney.Types.Money
  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Invoicing.Actions.IssueWizardState
  alias Firmowid.Invoicing.Calculations
  alias Firmowid.Invoicing.Changes
  alias Firmowid.Invoicing.ExpectedInvoice
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Validations
  alias Firmowid.Invoicing.VatExemption
  alias Firmowid.Invoicing.WizardState

  postgres do
    table "wizard_states"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete, index?: true

      reference :counterparty,
        match_tenant?: true,
        on_delete: {:nilify, [:counterparty_id]},
        index?: true

      reference :pro_forma, on_delete: :nilify, index?: true
      reference :expected_invoice, on_delete: :nilify, index?: true
      reference :transaction, on_delete: :nilify, index?: true
    end

    # Mirrors `Validations.ValidateBuyerOtherTaxId`, so no write path can mark another buyer.
    check_constraints do
      check_constraint :buyer_other_tax_id,
                       "wizard_states_buyer_other_tax_id_only_eu_company",
                       check: Validations.ValidateBuyerOtherTaxId.check_constraint(),
                       message: "may mark only the tax ID of a company in another EU country"
    end
  end

  code_interface do
    define :create, action: :create
    define :create_from_pro_forma, args: [:pro_forma_id]
    define :create_from_expected_invoice, args: [:expected_invoice_id]
    define :update_counterparty, action: :update_counterparty
    define :update_buyer_details, action: :update_buyer_details
    define :clear_counterparty, action: :clear_counterparty
    define :update_buyer_address, action: :update_buyer_address
    define :update_items, action: :update_items
    define :update_payment, action: :update_payment
    define :update_notes, action: :update_notes
    define :update_third_parties, action: :update_third_parties
    define :populate_from_invoice, action: :populate_from_invoice
    define :destroy, action: :destroy
    define :issue, args: [:state_id]
    define :issue_pro_forma, args: [:state_id, :number]
    define :preview, args: [:state_id]
  end

  actions do
    defaults [:read]

    action :preview, :struct do
      description "Preview the invoice collected in a browser wizard without persisting it."
      constraints instance_of: SalesInvoice

      argument :state_id, :uuid_v7, allow_nil?: false
      argument :invoice_number, :string
      argument :should_send_emails, :boolean, default: false

      run {IssueWizardState, preview?: true}
    end

    action :issue, :struct do
      description "Save as a draft or issue the invoice collected in a browser wizard, then discard its state."
      constraints instance_of: SalesInvoice

      argument :state_id, :uuid_v7, allow_nil?: false
      argument :invoice_number, :string
      argument :draft, :boolean, default: false
      argument :should_send_emails, :boolean, default: false
      argument :outside_ksef, :boolean, allow_nil?: false, default: false

      run IssueWizardState
    end

    action :issue_pro_forma, :struct do
      description "Issue the pro forma collected in a browser wizard, then discard its state."
      constraints instance_of: ProFormaInvoice

      argument :state_id, :uuid_v7, allow_nil?: false
      argument :number, :string, allow_nil?: false
      argument :should_send_email, :boolean, default: false

      run {IssueWizardState, pro_forma?: true}
    end

    # Its items go with it: the database deletes them along with the state.
    destroy :destroy do
      description "Delete a wizard draft and its items."
      primary? true
    end

    read :abandoned do
      description "List wizard states of all organizations that nobody has changed for 30 days."
      multitenancy :allow_global
      filter expr(updated_at < ago(30, :day))
    end

    destroy :expunge do
      description "Delete an abandoned wizard state of any organization and its items."
      multitenancy :allow_global
    end

    create :create do
      description "Create a new wizard draft for the current organization."
      primary? true
      accept [:organization_id, :ksef_invoice_kind]
    end

    create :create_from_pro_forma do
      description "Create a wizard draft of a pro forma's VAT invoice, complete up to the preview step."
      accept []

      argument :pro_forma_id, :uuid, allow_nil?: false

      argument :transaction_id, :uuid,
        description: "The transfer that paid the pro forma: the sale date is its booking date, otherwise today."

      change Changes.FillWizardFromProForma
    end

    create :create_from_expected_invoice do
      description "Create a wizard draft of an expected invoice, complete up to the preview step."
      accept []
      argument :expected_invoice_id, :uuid, allow_nil?: false
      change Changes.FillWizardFromExpectedInvoice
    end

    update :update_counterparty do
      description "Update counterparty fields and move the wizard to the items step."
      primary? true
      require_atomic? false

      accept [
        :counterparty_id,
        :buyer_type,
        :buyer_id,
        :buyer_full_name,
        :buyer_given_name,
        :buyer_surname,
        :buyer_pesel,
        :buyer_display_name,
        :buyer_address,
        :buyer_country,
        :buyer_address_country,
        :buyer_email,
        :buyer_phone,
        :buyer_description
      ]

      argument :save_buyer, :boolean,
        default: false,
        description: "Whether a buyer of no counterparty is saved as one."

      argument :buyer_krs, :string, description: "KRS number saved with the counterparty."
      argument :buyer_regon, :string, description: "REGON number saved with the counterparty."

      change {Changes.ValidateCountryCode, field: :buyer_country}
      change {Changes.ValidateCountryCode, field: :buyer_address_country}

      change {Changes.ClearIrrelevantBuyerFields,
              type_field: :buyer_type,
              company_fields: [:buyer_full_name],
              individual_fields: [:buyer_pesel, :buyer_given_name, :buyer_surname],
              country_field: :buyer_country,
              id_field: :buyer_id,
              pesel_field: :buyer_pesel}

      change {Changes.DeriveWizardBuyerDefaults, []}
      change set_attribute(:is_cash_account, nil), where: [changing(:invoice_type, to: :foreign)]
      change set_attribute(:step, :items)
      change Changes.SaveTypedBuyer, where: [argument_equals(:save_buyer, true)]

      validate {Validations.ValidateTaxId,
                id_field: :buyer_id,
                country_field: :buyer_country,
                pesel_field: :buyer_pesel,
                type_field: :buyer_type,
                other_tax_id_field: :buyer_other_tax_id}

      validate {Validations.ValidateNameFields,
                type_field: :buyer_type,
                full_name_field: :buyer_full_name,
                given_name_field: :buyer_given_name,
                surname_field: :buyer_surname}

      validate {Validations.ValidateBuyerIdRequired,
                id_field: :buyer_id, country_field: :buyer_country, pesel_field: :buyer_pesel, type_field: :buyer_type}

      validate present([:buyer_country]), message: gettext_noop("Country is required")
      validate present([:buyer_address]), message: gettext_noop("Address is required")
      validate {Validations.ValidateEuVatNumber, other_tax_id_field: :buyer_other_tax_id}
    end

    # The same buyer with its data corrected: unlike `update_counterparty`, derives nothing anew
    # and leaves the step, so the currency and the bank account chosen later stay.
    update :update_buyer_details do
      description "Correct the name, tax ID and address of the buyer the draft already has."
      require_atomic? false

      accept [
        :buyer_id,
        :buyer_full_name,
        :buyer_given_name,
        :buyer_surname,
        :buyer_display_name,
        :buyer_address,
        :buyer_address_country
      ]

      change {Changes.ValidateCountryCode, field: :buyer_address_country}

      validate {Validations.ValidateTaxId,
                id_field: :buyer_id,
                country_field: :buyer_country,
                pesel_field: :buyer_pesel,
                type_field: :buyer_type,
                other_tax_id_field: :buyer_other_tax_id}

      validate {Validations.ValidateNameFields,
                type_field: :buyer_type,
                full_name_field: :buyer_full_name,
                given_name_field: :buyer_given_name,
                surname_field: :buyer_surname}

      validate {Validations.ValidateBuyerIdRequired,
                id_field: :buyer_id, country_field: :buyer_country, pesel_field: :buyer_pesel, type_field: :buyer_type}

      validate present([:buyer_address]), message: gettext_noop("Address is required")
      validate {Validations.ValidateEuVatNumber, other_tax_id_field: :buyer_other_tax_id}
    end

    # Unlike `update_counterparty`, keeps the currency, reverse charge and bank account a
    # copied invoice brought, which that action derives anew from the buyer's country.
    update :clear_counterparty do
      description "Remove the buyer, leaving a draft like a new one to choose a buyer for. The third parties stay for the next buyer."
      require_atomic? false
      accept []

      change set_attribute(:counterparty_id, nil)
      change set_attribute(:buyer_id, nil)
      change set_attribute(:buyer_full_name, nil)
      change set_attribute(:buyer_given_name, nil)
      change set_attribute(:buyer_surname, nil)
      change set_attribute(:buyer_pesel, nil)
      change set_attribute(:buyer_display_name, nil)
      change set_attribute(:buyer_address, nil)
      change set_attribute(:buyer_country, "PL")
      change set_attribute(:buyer_address_country, nil)
      change set_attribute(:buyer_other_tax_id, false)
      change set_attribute(:buyer_email, nil)
      change set_attribute(:buyer_phone, nil)
      change set_attribute(:buyer_description, nil)
      change set_attribute(:step, :counterparty)
    end

    update :update_buyer_address do
      description "Set the buyer's address chosen for a copied invoice and move the wizard to the items step."
      require_atomic? false

      accept [:buyer_address, :buyer_address_country]
      change set_attribute(:step, :items)

      validate present([:buyer_address]), message: gettext_noop("Address is required")
    end

    update :update_items do
      description "Update draft items and move the wizard to the payment step."
      require_atomic? false

      accept [
        :ksef_invoice_kind,
        :currency,
        :is_reverse_charge,
        :is_cash_account,
        :vat_exemption_type,
        :vat_exemption_basis,
        :settlement_entries
      ]

      argument :items, {:array, :map}

      change manage_relationship(:items, type: :direct_control)
      change {Changes.NormalizeReverseChargeVatRates, source: :argument, field: :items}
      change set_attribute(:step, :payment)

      validate present([:currency]), message: gettext_noop("Currency is required")
      validate match(:currency, ~r/^[A-Z]{3}$/), message: gettext_noop("Invalid currency code")
      validate {Validations.ValidateItemsNotEmpty, field: :items, source: :argument}
      validate {Validations.ValidatePositiveItemQuantities, field: :items}
    end

    update :update_payment do
      description "Update payment details and move the wizard to the preview step."
      require_atomic? false

      accept [
        :sale_date,
        :due_date,
        :payment_method,
        :seller_account_number,
        :repeat_rhythm,
        :repeat_day,
        :repeat_until,
        :repeat_moves_month,
        :repeat_automatically
      ]

      validate {Validations.NotInPast, field: :repeat_until},
        where: present([:repeat_rhythm, :repeat_until])

      change set_attribute(:step, :preview)

      # A pro forma documents no sale, so it states no sale date.
      validate present([:sale_date]),
        message: gettext_noop("Sale date is required"),
        where: attribute_does_not_equal(:ksef_invoice_kind, :pro_forma)

      # An advance invoice is paid on issue, so issuing it sets its due date to the sale date.
      validate present([:due_date]),
        message: gettext_noop("Payment due date is required"),
        where: attribute_does_not_equal(:ksef_invoice_kind, :advance)

      validate present([:payment_method]), message: gettext_noop("Payment method is required")

      validate {Validations.ValidateSellerAccountForTransfer,
                payment_method_field: :payment_method, seller_account_field: :seller_account_number}
    end

    update :update_third_parties do
      description "Replace the third parties the invoice will name (FA(3) Podmiot3); issuing validates them."
      require_atomic? false
      accept [:third_parties]
    end

    update :update_notes do
      description "Update invoice and internal notes for the draft."
      require_atomic? false

      accept [:invoice_note, :internal_note]
    end

    # Purposefully bypasses payment validations; currency can change before sale_date,
    # due_date, and payment_method are filled, but we still need to clear stale IBAN.
    update :reset_bank_account do
      description "Clear the selected seller bank account on the draft."
      require_atomic? false
      change set_attribute(:seller_account_number, nil)
    end

    update :populate_from_invoice do
      description "Populate a draft from an existing invoice snapshot."
      require_atomic? false

      accept [
        :counterparty_id,
        :buyer_type,
        :buyer_id,
        :buyer_full_name,
        :buyer_given_name,
        :buyer_surname,
        :buyer_pesel,
        :buyer_display_name,
        :buyer_address,
        :buyer_country,
        :buyer_address_country,
        :buyer_other_tax_id,
        :buyer_email,
        :buyer_phone,
        :buyer_description,
        :invoice_type,
        :ksef_invoice_kind,
        :is_reverse_charge,
        :currency,
        :seller_account_number,
        :sale_date,
        :due_date,
        :payment_method,
        :invoice_note,
        :internal_note,
        :vat_exemption_type,
        :vat_exemption_basis,
        :settlement_entries,
        :third_parties
      ]

      argument :items, {:array, :map}

      change manage_relationship(:items, type: :direct_control)

      # Minimal validation -- the source invoice was already valid
      change {Changes.ValidateCountryCode, field: :buyer_country}
      change {Changes.ValidateCountryCode, field: :buyer_address_country}
    end
  end

  policies do
    bypass [{SystemActorRole, roles: [:wizard_state_expunger]}, action([:abandoned, :expunge])] do
      authorize_if always()
    end

    bypass {ActorRole, role: :admin} do
      authorize_if always()
    end

    # Other system actors: no access
    policy Firmowid.Checks.IsSystemActor do
      forbid_if always()
    end

    policy always() do
      description "Accountants and those who issue sales invoices can manage browser wizard state, including preview and issuance."
      authorize_if {Firmowid.Checks.AtLeastRole, role: :accountant}
      authorize_if {ActorRole, role: :sales_invoicing}
    end
  end

  changes do
    change {Changes.ClearVatExemptionBasis, []}
    change Changes.ResetBuyerOtherTaxId
    # An update that changes only items leaves the state's own fields as they were, and Ash then
    # skips its update with the timestamp; expunging abandoned states relies on it.
    change set_attribute(:updated_at, &DateTime.utc_now/0), on: [:update]
  end

  validations do
    validate Validations.ValidateBuyerOtherTaxId

    validate present(:vat_exemption_basis) do
      where attribute_equals(:vat_exemption_type, :other)
      message gettext_noop("Provide the legal basis for the VAT exemption.")
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :step, :atom,
      constraints: [one_of: [:counterparty, :items, :payment, :preview]],
      default: :counterparty,
      public?: true

    attribute :counterparty_id, :uuid_v7, public?: true

    attribute :buyer_type, :atom,
      constraints: [one_of: [:individual, :company]],
      default: :company,
      public?: true

    attribute :buyer_id, :string, public?: true
    attribute :buyer_full_name, :string, public?: true
    attribute :buyer_given_name, :string, public?: true
    attribute :buyer_surname, :string, public?: true
    attribute :buyer_pesel, :string, public?: true
    attribute :buyer_display_name, :string, public?: true
    attribute :buyer_address, :string, public?: true
    attribute :buyer_country, :string, public?: true, default: "PL"

    # The country of the buyer's address when it differs from the country of its tax ID; nil means
    # the address is in `buyer_country` (FA(3) Podmiot2/Adres/KodKraju).
    attribute :buyer_address_country, :string, public?: true

    # As on `SalesInvoice`: a company in another EU country identified by a tax ID other than its
    # EU VAT number (FA(3) KodKraju+NrID). Only a copied invoice brings it.
    attribute :buyer_other_tax_id, :boolean, allow_nil?: false, default: false, public?: true
    attribute :buyer_email, :string, public?: true
    attribute :buyer_phone, :string, public?: true
    attribute :buyer_description, :string, public?: true
    attribute :invoice_note, :string, public?: true
    attribute :internal_note, :string, public?: true

    attribute :vat_exemption_type, :atom,
      public?: true,
      allow_nil?: true,
      constraints: [one_of: VatExemption.valid_types()]

    attribute :vat_exemption_basis, :string,
      public?: true,
      allow_nil?: true,
      constraints: [max_length: 256, trim?: true, allow_empty?: false]

    attribute :invoice_type, :atom,
      constraints: [one_of: [:poland, :foreign]],
      default: :poland,
      public?: true

    attribute :ksef_invoice_kind, :atom,
      constraints: [one_of: [:vat, :advance, :pro_forma]],
      default: :vat,
      allow_nil?: false,
      public?: true

    attribute :is_reverse_charge, :boolean, default: false, public?: true
    # Nil until chosen: the issued invoice then starts with the organization's last choice.
    attribute :is_cash_account, :boolean, public?: true
    attribute :currency, :string, default: "PLN", public?: true
    attribute :seller_account_number, :string, public?: true

    # Charges and deductions of the invoice's settlement (FA(3) Rozliczenie), in their order.
    attribute :settlement_entries, {:array, Firmowid.Invoicing.Types.SettlementEntryInput},
      default: [],
      allow_nil?: false,
      public?: true

    # Third parties of the invoice (FA(3) Podmiot3), in their order; issuing validates them.
    attribute :third_parties, {:array, Firmowid.Invoicing.Types.ThirdPartyInput},
      default: [],
      allow_nil?: false,
      public?: true

    attribute :sale_date, :date, public?: true
    attribute :due_date, :date, public?: true

    attribute :payment_method, :atom,
      constraints: [one_of: [:cash, :card, :voucher, :check, :credit, :transfer, :mobile]],
      public?: true

    # The cycle issuing starts (`Firmowid.Invoicing.RecurringInvoice`); nil for a single invoice.
    attribute :repeat_rhythm, :atom,
      constraints: [one_of: [:monthly, :quarterly, :yearly]],
      public?: true

    attribute :repeat_day, :integer, constraints: [min: 1, max: 31], public?: true
    attribute :repeat_until, :date, public?: true

    # Whether a month in an item's name moves with each invoice of the cycle.
    attribute :repeat_moves_month, :boolean, allow_nil?: false, default: true, public?: true

    # Whether Firmowid issues the next ones by itself, or shows each in the inbox first.
    attribute :repeat_automatically, :boolean, allow_nil?: false, default: false, public?: true

    create_timestamp :inserted_at, type: :utc_datetime, public?: true
    update_timestamp :updated_at, type: :utc_datetime, public?: true
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
      attribute_type :uuid_v7
      attribute_writable? true
      public? true
    end

    belongs_to :counterparty, Firmowid.Invoicing.Counterparty do
      allow_nil? true
      define_attribute? false
      source_attribute :counterparty_id
    end

    # The pro forma whose invoice this is, and the transfer that paid it. Issuing links both.
    belongs_to :pro_forma, ProFormaInvoice do
      allow_nil? true
    end

    # The expected invoice this one is made from. Issuing links the two.
    belongs_to :expected_invoice, ExpectedInvoice do
      allow_nil? true
    end

    belongs_to :transaction, Firmowid.Finances.Transaction do
      allow_nil? true
    end

    has_many :items, WizardState.Item do
      destination_attribute :wizard_state_id
      sort index: :asc
    end
  end

  calculations do
    calculate :amount,
              Money,
              expr(
                if is_nil(currency) do
                  nil
                else
                  composite_type(
                    %{
                      currency: currency,
                      amount: if(is_nil(gross_value), do: 0, else: gross_value)
                    },
                    Money
                  )
                end
              )

    calculate :buyer_id_type,
              :atom,
              {Calculations.TaxIdType, other_tax_id: :buyer_other_tax_id} do
      description "Tax ID type for the buyer based on country, PESEL, buyer type and its other tax ID mark."
    end

    calculate :is_payment_complete,
              :boolean,
              expr(
                not is_nil(payment_method) and
                  (ksef_invoice_kind == :pro_forma or not is_nil(sale_date)) and
                  (ksef_invoice_kind == :advance or not is_nil(due_date))
              ) do
      description "Whether the payment step holds everything the preview needs; an advance invoice takes no due date and a pro forma no sale date."
    end

    # Display name calculation — mirrors SalesInvoice.buyer_display_name_label
    calculate :buyer_display_name_label,
              :string,
              expr(
                cond do
                  not is_nil(buyer_display_name) and buyer_display_name != "" ->
                    buyer_display_name

                  buyer_type == :company ->
                    buyer_full_name

                  true ->
                    buyer_given_name <> " " <> buyer_surname
                end
              )
  end

  aggregates do
    sum :net_value, :items, :net_value
    sum :vat_value, :items, :vat_value
    sum :gross_value, :items, :gross_value
  end
end
