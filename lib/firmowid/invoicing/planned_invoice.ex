defmodule Firmowid.Invoicing.PlannedInvoice do
  @moduledoc """
  The data of an invoice still to be issued, shared by `Firmowid.Invoicing.ExpectedInvoice` and by
  `Firmowid.Invoicing.RecurringInvoice`, the pattern its occurrences copy.
  """
  use Spark.Dsl.Fragment,
    of: Ash.Resource,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  alias AshMoney.Types.Money
  alias Firmowid.Invoicing.Types.ProFormaItem
  alias Firmowid.Invoicing.Types.SettlementEntryInput
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.Invoicing.VatExemption

  attributes do
    attribute :issue_date, :date do
      allow_nil? false
      public? true
      description "The day the invoice is planned to be issued."
    end

    attribute :payment_days, :integer do
      allow_nil? false
      public? true
      constraints min: 0
      description "The payment term in days, counted from the day the invoice is issued."
    end

    # What the client will be asked to pay: the lines' gross with the settlement's charges and
    # deductions. Saved, so a list shows it without calculating every line.
    attribute :amount, Money, allow_nil?: false, public?: true

    attribute :invoice_type, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:poland, :foreign]]

    attribute :payment_method, :atom,
      public?: true,
      constraints: [one_of: [:cash, :card, :voucher, :check, :credit, :transfer, :mobile]]

    attribute :currency, :string, allow_nil?: false, public?: true
    attribute :is_reverse_charge, :boolean, allow_nil?: false, default: false, public?: true
    # Nil until chosen: the issued invoice then takes the organization's usual choice.
    attribute :is_cash_account, :boolean, public?: true

    attribute :vat_exemption_type, :atom,
      public?: true,
      constraints: [one_of: VatExemption.valid_types()]

    attribute :vat_exemption_basis, :string, public?: true, constraints: [max_length: 256]
    attribute :invoice_note, :string, public?: true
    # Visible inside Firmowid only, never on the document.
    attribute :internal_note, :string
    # Nil until chosen: the issued invoice then takes the default account of its currency.
    attribute :seller_account_number, :string, public?: true

    attribute :buyer_type, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:individual, :company]]

    attribute :buyer_id, :string, public?: true
    attribute :buyer_full_name, :string, public?: true
    attribute :buyer_given_name, :string, public?: true
    attribute :buyer_surname, :string, public?: true
    attribute :buyer_pesel, :string, public?: true
    attribute :buyer_display_name, :string, public?: true
    attribute :buyer_address, :string, public?: true
    attribute :buyer_country, :string, public?: true
    attribute :buyer_address_country, :string, public?: true
    attribute :buyer_other_tax_id, :boolean, allow_nil?: false, default: false, public?: true
    attribute :buyer_email, :string, public?: true
    attribute :buyer_phone, :string, public?: true
    attribute :buyer_description, :string, public?: true

    attribute :items, {:array, ProFormaItem}, allow_nil?: false, public?: true

    attribute :settlement_entries, {:array, SettlementEntryInput},
      allow_nil?: false,
      default: [],
      public?: true

    attribute :third_parties, {:array, ThirdPartyInput},
      allow_nil?: false,
      default: [],
      public?: true
  end

  relationships do
    belongs_to :counterparty, Firmowid.Invoicing.Counterparty, allow_nil?: true, public?: true
  end

  calculations do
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
end
