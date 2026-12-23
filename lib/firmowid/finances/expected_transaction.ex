defmodule Firmowid.Finances.ExpectedTransaction do
  @moduledoc """
  An expected cash movement, such as the payment an invoice paid on issue documents, fulfilled
  only by explicitly linked bank transactions.

  Expectations and bank transactions link many to many, like invoices and transactions: a
  payment gateway's payout fulfils the expectations of many orders, and an expectation may be
  paid in parts. A bank transaction that fulfils an expectation is matched, and an invoice whose
  payment is expected counts as paid.
  """
  use Ash.Resource,
    domain: Firmowid.Finances,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    simple_notifiers: [Firmowid.Core.Notifiers.InboxChanged]

  use Gettext, backend: Firmowid.Gettext

  alias AshMoney.Types.Money
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Finances.ExpectedTransaction.Fulfilment
  alias Firmowid.Invoicing.SalesInvoiceExpectedTransaction
  alias Firmowid.Resource

  require Resource

  postgres do
    table "expected_transactions"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      primary? true

      description "Record an expected cash movement, optionally the payment of sales invoices, " <>
                    "without creating a bank transaction."

      accept [:date, :amount, :description, :counterparty_name]
      argument :sales_invoice_ids, {:array, :uuid}, default: []

      # Only the tax forecast marks an expectation as its own; a person cannot pass it.
      argument :forecast_key, :string, public?: false

      change manage_relationship(:sales_invoice_ids, :sales_invoices, type: :append)

      change set_attribute(:forecast_key, arg(:forecast_key)) do
        where present(:forecast_key)
      end
    end

    create :create_manual do
      description "Record a cash movement a person expects. It is no invoice's payment, so it marks none as paid."
      accept [:date, :amount, :description, :counterparty_name]
    end

    update :update_manual do
      description "Change an expectation a person recorded; a null field stays as it is."
      accept []
      require_atomic? false

      # Arguments instead of accepted attributes: a strict tool schema makes the model send every
      # field, with null for those it leaves alone, and an accepted null would erase them.
      argument :date, :date
      argument :amount, Money
      argument :description, :string
      argument :counterparty_name, :string

      validate __MODULE__.Validations.Manual
      change set_attribute(:date, arg(:date), set_when_nil?: false)
      change set_attribute(:amount, arg(:amount), set_when_nil?: false)
      change set_attribute(:description, arg(:description), set_when_nil?: false)
      change set_attribute(:counterparty_name, arg(:counterparty_name), set_when_nil?: false)
    end

    destroy :destroy_manual do
      description "Delete an expectation a person recorded that no bank transaction fulfils."
      require_atomic? false
      validate __MODULE__.Validations.Manual
      validate __MODULE__.Validations.NotFulfilled
    end

    update :update_forecast do
      description "Recalculate an expectation kept by the tax forecast: its date, amount and description."
      accept [:date, :amount, :description]
    end

    read :list do
      description "List expectations with optional date, fulfilment and tax forecast filters."
      argument :date_from, :date
      argument :date_to, :date
      argument :fulfilled, :boolean

      argument :forecast, :boolean,
        description: "true for the expectations kept by the tax forecast, false for all the others."

      prepare build(filter: expr(date >= ^arg(:date_from))) do
        where present(:date_from)
      end

      prepare build(filter: expr(date <= ^arg(:date_to))) do
        where present(:date_to)
      end

      prepare build(filter: expr(is_fulfilled == ^arg(:fulfilled))) do
        where present(:fulfilled)
      end

      prepare build(filter: expr(is_nil(forecast_key) != ^arg(:forecast))) do
        where present(:forecast)
      end
    end

    update :connect_transactions do
      description "Fulfil the expectation with bank transactions that are not matched to anything else."
      primary? true
      require_atomic? false
      argument :transaction_ids, {:array, :uuid}, allow_nil?: false

      validate argument_does_not_equal(:transaction_ids, []),
        message: gettext_noop("Select at least one transaction.")

      change __MODULE__.Changes.ValidateTransactionAvailability
      change manage_relationship(:transaction_ids, :transactions, type: :append)
    end

    update :disconnect_transactions do
      description "Remove a wrong fulfilment; the transactions become pending again."
      require_atomic? false
      argument :transaction_ids, {:array, :uuid}, allow_nil?: false

      validate argument_does_not_equal(:transaction_ids, []),
        message: gettext_noop("Select at least one transaction.")

      change manage_relationship(:transaction_ids, :transactions, type: :remove)
    end
  end

  policies do
    # Issuing an invoice paid on issue records its payment, and returning it to a draft withdraws it.
    bypass {SystemActorRole, roles: [:sales_invoice_processor]} do
      authorize_if action_type([:read, :create, :destroy])
    end

    bypass [
      {SystemActorRole, roles: [:invoice_matcher, :analysis_reader, :tax_forecaster]},
      action_type(:read)
    ] do
      authorize_if always()
    end

    # The daily tax forecast adds, recalculates and removes only its own expectations that no bank
    # transaction fulfils.
    bypass [{SystemActorRole, roles: [:tax_forecaster]}, action(:create)] do
      authorize_if always()
    end

    bypass [{SystemActorRole, roles: [:tax_forecaster]}, action([:update_forecast, :destroy])] do
      authorize_if expr(not is_nil(forecast_key) and not is_fulfilled)
    end

    # Only the tax forecast recalculates its expectations.
    policy action(:update_forecast) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {AtLeastRole, role: :invoicing}
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if {AtLeastRole, role: :accountant}
    end
  end

  pub_sub do
    module FirmowidWeb.Core.Endpoint
    prefix "expected_transaction"

    publish_all :create, ["updated", :_tenant]
    publish_all :update, ["updated", :_tenant]
    publish_all :destroy, ["updated", :_tenant]
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :date, :date, allow_nil?: false, public?: true

    attribute :amount, Money do
      allow_nil? false
      public? true
      description "Signed amount: income is positive, expenses are negative."
    end

    attribute :description, :string, allow_nil?: false, public?: true
    attribute :counterparty_name, :string, public?: true

    attribute :forecast_key, :string do
      public? true

      description "Marks an expectation kept by the tax forecast, such as `vat:2026-11` or " <>
                    "`zus:2026-11:<member id>`: the forecast recalculates it until a bank transaction fulfils it."
    end

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    many_to_many :transactions, Firmowid.Finances.Transaction do
      public? true
      through Fulfilment
      source_attribute_on_join_resource :expected_transaction_id
      destination_attribute_on_join_resource :transaction_id
    end

    many_to_many :sales_invoices, Firmowid.Invoicing.SalesInvoice do
      public? true
      through SalesInvoiceExpectedTransaction
      source_attribute_on_join_resource :expected_transaction_id
      destination_attribute_on_join_resource :sales_invoice_id
    end
  end

  calculations do
    calculate :is_fulfilled, :boolean, expr(exists(transactions, true)) do
      public? true
      description "Whether a bank transaction fulfils the expectation."
    end

    calculate :is_invoice_payment, :boolean, expr(exists(sales_invoices, true)) do
      description "Whether the expectation is the payment of an invoice paid on issue."
    end
  end

  identities do
    identity :unique_forecast_key, [:forecast_key]
  end
end
