defmodule Firmowid.Invoicing.CostInvoiceTransaction do
  @moduledoc """
  Join resource linking cost invoices to bank transactions.

  This is an implementation detail of the `many_to_many :transactions`
  relationship on `CostInvoice`. All connection/disconnection logic
  lives in `CostInvoice.connect_transactions` / `disconnect_transactions`
  actions, exposed via `Invoicing` domain code interface.

  Its `amount` is how much of the invoice's amount due the link covers, as in `SalesInvoiceTransaction`:
  in the invoice's currency and never negative, though the invoice and the transfer are. A link without
  it settles the whole invoice: so does every link made before amounts were kept, a refund from the seller
  and a transfer in another currency (`Changes.AssignTransferAmounts`).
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
    table "cost_invoices_transactions"
    repo Firmowid.Repo

    # A link joins rows of one organization, and the database checks it.
    references do
      reference :cost_invoice, match_tenant?: true, on_delete: :delete
      reference :transaction, match_tenant?: true, on_delete: :delete
    end

    # Whether an invoice is paid is looked up from its side.
    custom_indexes do
      index [:cost_invoice_id]
    end

    # An empty amount passes.
    check_constraints do
      check_constraint :amount, "cost_invoices_transactions_amount_not_negative",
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
    defaults [:read, :destroy, create: [:cost_invoice_id, :transaction_id, :amount]]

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
    bypass {SystemActorRole, roles: [:invoice_matcher, :cost_invoice_processor]} do
      authorize_if always()
    end

    bypass {SystemActorRole, roles: [:analysis_reader, :ksef_digest, :tax_forecaster]} do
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
        "How much of the invoice's amount due the link covers, in the invoice's currency and without a minus; " <>
          "empty when it settles the whole invoice."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :cost_invoice, Firmowid.Invoicing.CostInvoice do
      allow_nil? false
      attribute_public? true
    end

    belongs_to :transaction, Firmowid.Finances.Transaction do
      allow_nil? false
      attribute_public? true
    end
  end

  identities do
    identity :unique_link, [:cost_invoice_id, :transaction_id]
  end
end
