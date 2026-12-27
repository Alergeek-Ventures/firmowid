defmodule Firmowid.Invoicing.ExpectedInvoice do
  @moduledoc """
  A sales invoice the company expects to issue on a given day, such as a stage of a signed contract.

  It is not an invoice: it has no number, never goes to KSeF and counts towards neither sales nor
  taxes, so it is a resource of its own rather than a kind of `Firmowid.Invoicing.SalesInvoice`: no
  reader of sales has to leave it out. Each one is independent, with its own date, lines and amount.

  When its day comes it becomes an ordinary invoice, once. It names no seller, as the invoice takes
  the company's details of the day it is issued, and keeps a payment term in days rather than a due
  date, which counts from that day too.

  ## Actions

    * `:list` — expected invoices by planned date, optionally only the open ones
    * `:create` / `:update` — save data an invoice could be issued with, validated as one
    * `:skip` / `:unskip` — this one will not be issued, or will be after all
    * `:link_invoice` — remember the invoice made from it; one expected invoice gets one invoice
    * `:create_invoice_draft` — save that invoice as a draft and link it. In the browser
      `Firmowid.Invoicing.WizardState` makes the invoice, see its `:create_from_expected_invoice`
    * `:destroy` — delete it; an invoice made from it stays
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  use Gettext, backend: Firmowid.Gettext

  alias AshMoney.Types.Money
  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.IsSystemActor
  alias Firmowid.Checks.PlanIncludes
  alias Firmowid.Invoicing.Actions
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Types.ExpectedInvoiceInput
  alias Firmowid.Invoicing.Types.ProFormaItem
  alias Firmowid.Invoicing.Types.SettlementEntryInput
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.Invoicing.VatExemption
  alias Firmowid.Resource

  require Resource

  # What it shares with an invoice, under the same names.
  @document_fields [
    :invoice_type,
    :payment_method,
    :currency,
    :is_reverse_charge,
    :is_cash_account,
    :vat_exemption_type,
    :vat_exemption_basis,
    :invoice_note,
    :internal_note,
    :counterparty_id,
    :seller_account_number,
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
    :buyer_description
  ]

  @doc "The fields it shares with `Firmowid.Invoicing.SalesInvoice`, under the same names."
  @spec document_fields() :: [atom()]
  def document_fields, do: @document_fields

  postgres do
    table "expected_invoices"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      reference :counterparty, on_delete: :nilify
      reference :sales_invoice, on_delete: :nilify
    end

    custom_indexes do
      index [:organization_id, :issue_date]
      index [:counterparty_id]
      index [:sales_invoice_id]
    end
  end

  actions do
    defaults [:read, :destroy]

    read :list do
      description "List expected invoices by their planned issue date, the earliest first."
      argument :date_from, :date, description: "Inclusive start of the planned issue date range."
      argument :date_to, :date, description: "Inclusive end of the planned issue date range."

      argument :open, :boolean,
        description: "true for those still to be issued, false for those skipped or already invoiced."

      filter expr(is_nil(^arg(:date_from)) or issue_date >= ^arg(:date_from))
      filter expr(is_nil(^arg(:date_to)) or issue_date <= ^arg(:date_to))
      filter expr(is_nil(^arg(:open)) or is_open == ^arg(:open))
      prepare build(sort: [issue_date: :asc, id: :asc])
      pagination offset?: true, countable: true, required?: false, default_limit: 50
    end

    create :create do
      description "Save an invoice expected to be issued on a later day. Its data is validated as an invoice."
      primary? true
      accept []
      argument :expected_invoice, ExpectedInvoiceInput, allow_nil?: false

      change __MODULE__.Changes.ApplyInput
    end

    update :update do
      description "Change an expected invoice that is still to be issued; a null field stays as it is."
      primary? true
      require_atomic? false
      accept []
      argument :expected_invoice, ExpectedInvoiceInput, allow_nil?: false

      change get_and_lock_for_update()
      change __MODULE__.Changes.RequireOpen
      change __MODULE__.Changes.ApplyInput
    end

    update :skip do
      description "Mark that this invoice will not be issued."
      require_atomic? false
      accept []

      change get_and_lock_for_update()
      change __MODULE__.Changes.RequireOpen
      change set_attribute(:skipped_at, &DateTime.utc_now/0)
    end

    update :unskip do
      description "Expect a skipped invoice again."
      accept []
      change set_attribute(:skipped_at, nil)
    end

    update :link_invoice do
      description "Remember the invoice made from it. Fails when it already has one or was skipped."
      require_atomic? false
      accept [:sales_invoice_id]

      # On the locked row, so two open wizards cannot make two invoices.
      change get_and_lock_for_update()
      change __MODULE__.Changes.RequireOpen
    end

    action :create_invoice_draft, :struct do
      description "Save an expected invoice as a draft of a VAT invoice and link the two."
      constraints instance_of: SalesInvoice

      argument :expected_invoice_id, :uuid_v7,
        allow_nil?: false,
        description: "ID of the expected invoice, from list_expected_invoices."

      run Actions.DraftInvoiceFromExpected
    end
  end

  policies do
    policy IsSystemActor do
      forbid_if always()
    end

    policy action_type(:read) do
      # Refused, not filtered to nothing, so `Ash.can?/2` tells who may open the pages.
      access_type :strict
      authorize_if {AtLeastRole, role: :invoicing}
      authorize_if {ActorRole, role: :sales_invoicing}
    end

    # Only adding: after a move to a lower plan the saved ones can still be changed and issued.
    policy action_type(:create) do
      authorize_if {PlanIncludes, feature: :expected_invoices}
    end

    policy action_type([:create, :update, :destroy, :action]) do
      authorize_if {AtLeastRole, role: :accountant}
      authorize_if {ActorRole, role: :sales_invoicing}
    end
  end

  pub_sub do
    module FirmowidWeb.Core.Endpoint
    prefix "expected_invoice"

    publish_all :create, ["created", :_tenant]
    publish_all :update, ["updated", :_tenant]
    publish_all :destroy, ["destroyed", :_tenant]
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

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

    attribute :skipped_at, :utc_datetime do
      public? true
      description "When a person decided it will not be issued; null otherwise."
    end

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

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :counterparty, Firmowid.Invoicing.Counterparty do
      allow_nil? true
      public? true
      attribute_writable? true
    end

    # The invoice made from it. Deleting its draft clears the link, so another can be made.
    belongs_to :sales_invoice, SalesInvoice do
      allow_nil? true
      public? true
      attribute_writable? true
    end
  end

  calculations do
    calculate :is_open, :boolean, expr(is_nil(skipped_at) and is_nil(sales_invoice_id)) do
      public? true
      description "Whether it is still to be issued: neither skipped nor made into an invoice."
    end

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

  @doc "Why nothing can be done with one that is no longer open, in English for Gettext, or nil."
  @spec closed_message(t()) :: String.t() | nil
  def closed_message(%{sales_invoice_id: id}) when not is_nil(id),
    do: gettext_noop("An invoice was already created from this forecast.")

  def closed_message(%{skipped_at: at}) when not is_nil(at), do: gettext_noop("This forecast was skipped.")

  def closed_message(_open), do: nil
end
