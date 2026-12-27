defmodule Firmowid.Invoicing.ProFormaInvoice do
  @moduledoc """
  A pro forma: a request for payment that looks like an invoice but is not one.

  It never goes to KSeF and counts towards neither sales nor taxes, so it is a resource of its own
  rather than a kind of `Firmowid.Invoicing.SalesInvoice`: no reader of sales has to leave it out.

  An issued pro forma never changes. It keeps the seller's and the buyer's details as they were, and
  a mistake is fixed by deleting it and issuing another. `Firmowid.Invoicing.ProFormaInvoice.Document`
  turns it into the document the client gets.

  ## Actions

    * `:preview` — validate a pro forma's data and calculate its document, saving nothing
    * `:issue` — save a pro forma whose data was validated by `:preview`
    * `:issue_from_input` — both at once, for the AI tools and the public API
    * `:send_email` — queue the e-mail with the PDF to the client
    * `:record_email` — record how that e-mail ended
    * `:link_invoice` — remember the invoice made from the pro forma; one pro forma gets one invoice
    * `:create_invoice_draft` — save that invoice as a draft and link it. In the browser
      `Firmowid.Invoicing.WizardState` makes the invoice, see its `:create_from_pro_forma`
    * `:destroy` — delete the pro forma; an invoice made from it stays
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    simple_notifiers: [Firmowid.Core.Notifiers.InboxChanged]

  use Gettext, backend: Firmowid.Gettext

  alias AshMoney.Types.Money
  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.IsSystemActor
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Invoicing.Actions
  alias Firmowid.Invoicing.Calculations
  alias Firmowid.Invoicing.Changes
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Types.ProFormaInput
  alias Firmowid.Invoicing.Types.ProFormaItem
  alias Firmowid.Invoicing.Types.SettlementEntryInput
  alias Firmowid.Invoicing.Types.ThirdPartyInput
  alias Firmowid.Invoicing.VatExemption
  alias Firmowid.Resource

  require Resource

  # What a pro forma keeps of the invoice it was previewed as.
  @document_fields [
    :invoice_type,
    :issue_date,
    :due_date,
    :payment_method,
    :currency,
    :is_reverse_charge,
    :is_cash_account,
    :vat_exemption_type,
    :vat_exemption_basis,
    :invoice_note,
    :internal_note,
    :counterparty_id,
    :seller_nip,
    :seller_vat_prefix,
    :seller_display_name,
    :seller_address,
    :seller_name,
    :seller_surname,
    :seller_account_number,
    :seller_account_swift,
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

  @doc "The fields a pro forma shares with `Firmowid.Invoicing.SalesInvoice`, under the same names."
  @spec document_fields() :: [atom()]
  def document_fields, do: @document_fields

  @doc "The error of making a second invoice from one pro forma, in English for Gettext."
  @spec already_invoiced_message() :: String.t()
  def already_invoiced_message, do: gettext_noop("An invoice was already created from this pro forma.")

  postgres do
    table "pro_forma_invoices"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      reference :counterparty, on_delete: :nilify
      reference :sales_invoice, on_delete: :nilify
    end

    custom_indexes do
      index [:counterparty_id]
      index [:sales_invoice_id]
    end
  end

  code_interface do
    define :by_id, action: :read, get_by: [:id]
    define :issue
    define :send_email
    define :record_email
    define :link_invoice
    define :destroy
  end

  actions do
    defaults [:read, :destroy]

    read :list do
      description "List pro formas, the newest first."
      argument :number, :string
      argument :date_from, :date, description: "Inclusive start of the issue date range."
      argument :date_to, :date, description: "Inclusive end of the issue date range."

      filter expr(is_nil(^arg(:number)) or number == ^arg(:number))
      filter expr(is_nil(^arg(:date_from)) or issue_date >= ^arg(:date_from))
      filter expr(is_nil(^arg(:date_to)) or issue_date <= ^arg(:date_to))
      prepare build(sort: [issue_date: :desc, inserted_at: :desc, id: :desc])
      pagination offset?: true, countable: true, required?: false, default_limit: 50
    end

    create :issue do
      description "Save an issued pro forma. Its data must come from a validated invoice preview."
      primary? true
      accept [:number, :items, :settlement_entries, :third_parties, :amount] ++ @document_fields
      argument :should_send_email, :boolean, default: false
      argument :confirmation_id, :uuid_v7

      # Confirming the same preview twice then finds the pro forma instead of issuing another one.
      change set_attribute(:id, arg(:confirmation_id)) do
        where present(:confirmation_id)
      end

      change {Changes.EnqueueProFormaEmail, []}, where: argument_equals(:should_send_email, true)
    end

    update :send_email do
      description "Queue the e-mail with the pro forma's PDF to the client."
      require_atomic? false
      accept []
      change {Changes.EnqueueProFormaEmail, []}
    end

    update :record_email do
      description "Record whether the e-mail with the pro forma was sent."
      primary? true
      require_atomic? false
      accept [:email_status, :emailed_to, :emailed_at]
    end

    update :link_invoice do
      description "Remember the invoice made from the pro forma. Fails when it already has one."
      require_atomic? false
      accept [:sales_invoice_id]

      # After the row is locked, so two open wizards cannot make two invoices.
      change get_and_lock_for_update()

      change before_action(fn changeset, _context ->
               if is_nil(changeset.data.sales_invoice_id),
                 do: changeset,
                 else: Ash.Changeset.add_error(changeset, message: already_invoiced_message())
             end)
    end

    action :preview, :struct do
      description "Validate and calculate a pro forma without saving it."
      constraints instance_of: SalesInvoice
      argument :pro_forma, ProFormaInput, allow_nil?: false
      run {Actions.IssueProForma, preview?: true}
    end

    action :issue_from_input, :struct do
      description "Validate a pro forma's data and issue it, with the next free number unless one is given."
      constraints instance_of: __MODULE__
      argument :pro_forma, ProFormaInput, allow_nil?: false
      argument :confirmation_id, :uuid_v7, public?: false
      run Actions.IssueProForma
    end

    action :create_invoice_draft, :struct do
      description "Save a VAT invoice draft with a pro forma's data and link it to the pro forma."
      constraints instance_of: SalesInvoice

      argument :pro_forma_id, :uuid_v7,
        allow_nil?: false,
        description: "ID of the pro forma, from list_pro_formas."

      argument :sale_date, :date,
        allow_nil?: false,
        description: "The day of the sale, or the day the payment arrived when the buyer paid before it."

      argument :due_date, :date, description: "Leave null for the pro forma's own payment term, counted from today."

      run Actions.DraftInvoiceFromProForma
    end
  end

  policies do
    bypass {SystemActorRole, roles: [:sales_invoice_processor, :invoice_matcher]} do
      authorize_if action_type(:read)
    end

    bypass {SystemActorRole, roles: [:sales_invoice_processor]} do
      authorize_if action(:record_email)
    end

    policy IsSystemActor do
      forbid_if always()
    end

    policy action_type(:read) do
      # Refused, not filtered to nothing, so `Ash.can?/2` tells who may open the pages.
      access_type :strict
      authorize_if {AtLeastRole, role: :invoicing}
      authorize_if {ActorRole, role: :sales_invoicing}
    end

    policy action_type([:create, :update, :destroy, :action]) do
      authorize_if {AtLeastRole, role: :accountant}
      authorize_if {ActorRole, role: :sales_invoicing}
    end

    # Only the e-mail job knows how the sending ended.
    policy action(:record_email) do
      forbid_if always()
    end
  end

  pub_sub do
    module FirmowidWeb.Core.Endpoint
    prefix "pro_forma_invoice"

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

    attribute :number, :string,
      allow_nil?: false,
      public?: true,
      constraints: [max_length: 256]

    attribute :invoice_type, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:poland, :foreign]]

    attribute :issue_date, :date, allow_nil?: false, public?: true
    attribute :due_date, :date, allow_nil?: false, public?: true

    attribute :payment_method, :atom,
      public?: true,
      constraints: [one_of: [:cash, :card, :voucher, :check, :credit, :transfer, :mobile]]

    attribute :currency, :string, allow_nil?: false, public?: true

    # What the client is asked to pay: the lines' gross with the settlement's charges and deductions.
    # Saved, so a list shows it without calculating every line.
    attribute :amount, Money, allow_nil?: false, public?: true

    attribute :is_reverse_charge, :boolean, allow_nil?: false, default: false, public?: true
    attribute :is_cash_account, :boolean, allow_nil?: false, default: false, public?: true

    attribute :vat_exemption_type, :atom,
      public?: true,
      constraints: [one_of: VatExemption.valid_types()]

    attribute :vat_exemption_basis, :string, public?: true, constraints: [max_length: 256]

    attribute :invoice_note, :string, public?: true
    # Visible inside Firmowid only, never on the document.
    attribute :internal_note, :string

    attribute :seller_nip, :string, public?: true
    attribute :seller_vat_prefix, :string, public?: true
    attribute :seller_display_name, :string, public?: true
    attribute :seller_address, :string, public?: true
    attribute :seller_name, :string, public?: true
    attribute :seller_surname, :string, public?: true
    attribute :seller_account_number, :string, public?: true
    attribute :seller_account_swift, :string, public?: true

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

    # The latest e-mail to the client; nil until one is asked for.
    attribute :email_status, :atom,
      public?: true,
      constraints: [one_of: [:sending, :sent, :failed]]

    attribute :emailed_to, :string, public?: true
    attribute :emailed_at, :utc_datetime, public?: true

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

    # The invoice made from the pro forma. Deleting its draft clears the link, so another can be made.
    belongs_to :sales_invoice, SalesInvoice do
      allow_nil? true
      public? true
      attribute_writable? true
    end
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

    calculate :totals, :map, Calculations.ProFormaTotals do
      description "The sums of the lines, before the settlement's charges and deductions."
      public? true

      constraints fields: [
                    net_value: [type: :decimal],
                    vat_value: [type: :decimal],
                    gross_value: [type: :decimal]
                  ]
    end
  end

  identities do
    identity :unique_number, [:number], message: gettext_noop("This number is already in use.")
  end
end
