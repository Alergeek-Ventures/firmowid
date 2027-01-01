defmodule Firmowid.Invoicing.SalesInvoiceTransaction do
  @moduledoc """
  Join resource linking sales invoices to bank transactions.

  This is an implementation detail of the `many_to_many :transactions`
  relationship on `SalesInvoice`. All connection/disconnection logic
  lives in `SalesInvoice.connect_transactions` / `disconnect_transactions`
  actions, exposed via `Invoicing` domain code interface.

  One pair has one row. Its `amount` is how much of the invoice's amount due the link covers, in the
  invoice's currency: never negative, and zero for a second payment of an invoice paid already. A
  link without it settles the whole invoice, whatever the transfer was: so does every link made
  before amounts were kept, one whose sides cannot be compared, such as a transfer in another
  currency, and one automatic matching makes when the difference is small or the invoice came with an
  imported history (`Changes.AssignTransferAmounts`).
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias AshMoney.Types.Money
  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Resource

  require Resource

  postgres do
    table "sales_invoices_transactions"
    repo Firmowid.Repo

    # A link joins rows of one organization, and the database checks it.
    references do
      reference :sales_invoice, match_tenant?: true, on_delete: :delete
      reference :transaction, match_tenant?: true, on_delete: :delete
    end

    # Whether an invoice is paid is looked up from its side.
    custom_indexes do
      index [:sales_invoice_id]
    end

    # An empty amount passes.
    check_constraints do
      check_constraint :amount, "sales_invoices_transactions_amount_not_negative",
        check: "(amount).amount >= 0",
        message: "cannot be negative"
    end
  end

  code_interface do
    define :read, action: :read
    define :create, action: :create
    define :set_amount, action: :set_amount
    define :destroy, action: :destroy
  end

  actions do
    defaults [:read, :destroy, create: [:sales_invoice_id, :transaction_id, :amount]]

    update :set_amount do
      description "Change how much of the invoice the link covers. The caller keeps it within what both sides have."
      accept [:amount]
      require_attributes [:amount]
    end
  end

  policies do
    bypass {ActorRole, role: :admin} do
      authorize_if always()
    end

    # Matcher and invoice processors: full access
    bypass {SystemActorRole, roles: [:invoice_matcher, :sales_invoice_processor]} do
      authorize_if always()
    end

    bypass {SystemActorRole, roles: [:analysis_reader, :tax_forecaster]} do
      authorize_if action_type(:read)
    end

    # Other system actors: no access
    policy Firmowid.Checks.IsSystemActor do
      forbid_if always()
    end

    # :accountant and above: all actions
    policy {AtLeastRole, role: :accountant} do
      authorize_if always()
    end

    policy [action_type(:read), {AtLeastRole, role: :invoicing}] do
      authorize_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :organization_id, :uuid, allow_nil?: false

    attribute :amount, Money,
      public?: true,
      description:
        "How much of the invoice's amount due the link covers, in the invoice's currency; " <>
          "empty when it settles the whole invoice."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :sales_invoice, Firmowid.Invoicing.SalesInvoice do
      allow_nil? false
      attribute_public? true
    end

    belongs_to :transaction, Firmowid.Finances.Transaction do
      allow_nil? false
      attribute_public? true
    end
  end

  identities do
    identity :unique_link, [:sales_invoice_id, :transaction_id]
  end
end
