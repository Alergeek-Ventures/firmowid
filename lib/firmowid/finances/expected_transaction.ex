defmodule Firmowid.Finances.ExpectedTransaction do
  @moduledoc """
  An expected cash movement, such as the payment an invoice paid on issue documents, fulfilled
  only by explicitly linked bank transactions.

  Expectations and bank transactions link many to many, like invoices and transactions: a
  payment gateway's payout fulfils the expectations of many orders, and an expectation may be
  paid in parts. A bank transaction that fulfils an expectation is matched, and an invoice whose
  payment is expected counts as paid.

  Some expectations are kept by an automation: the tax forecast recalculates its own, and an invoice
  paid on issue adds one, which follows the corrections of an advance invoice. A person may still
  correct their date and amount. The expectation then remembers what the automation had set and when
  it was edited (`edited_at`), and from then on automations leave it alone until the person takes the
  edit back (`restore_automatic`). Any new automation that writes expectations has to skip the edited
  ones, or change only the values it restores; only an invoice that is withdrawn, or an advance
  invoice corrected to zero, takes its expected payment with it, edited or not, as it no longer counts
  as paid.

  A transfer the bank has not booked yet is an expectation too (`bank_account_id`), so that it shows
  before it is booked. Every synchronization of its account replaces all of them with what the bank
  reports now (`PendingAtBank`). The booked transfer takes the place of such an expectation instead of
  fulfilling it, and is then matched like any other. So nobody edits, deletes or fulfils one, and
  whatever compares transfers with expected payments leaves them out (`pending_at_bank: false`).

  The event log keeps who linked a bank transaction to an expectation and what was unlinked again
  (`Firmowid.Events.Event`). Its other actions leave no event.
  """
  use Ash.Resource,
    domain: Firmowid.Finances,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshEvents.Events],
    notifiers: [Ash.Notifier.PubSub],
    simple_notifiers: [Firmowid.Core.Notifiers.InboxChanged]

  use Gettext, backend: Firmowid.Gettext

  alias AshMoney.Types.Money
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Finances.ExpectedTransaction.Fulfilment
  alias Firmowid.Invoicing.Calculations.TransactionMatch
  alias Firmowid.Invoicing.Changes.DropRepeatedTransactionIds
  alias Firmowid.Invoicing.Changes.RecordManualMatch
  alias Firmowid.Invoicing.SalesInvoiceExpectedTransaction
  alias Firmowid.Resource
  alias Firmowid.Taxes.Changes.RecalculateForecasts

  require Resource

  @kept_by_bank gettext_noop(
                  "The bank has not booked this transaction yet. Firmowid updates it with every synchronization, " <>
                    "so it cannot be changed, deleted or linked."
                )

  postgres do
    table "expected_transactions"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      reference :bank_account, on_delete: :delete, index?: true
    end
  end

  events do
    event_log Firmowid.Events.Event
    only_actions [:connect_transactions, :disconnect_transactions]
  end

  code_interface do
    define :follow_correction, args: [:amount]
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

    create :create_pending_at_bank do
      description "Record a transfer the bank reports as not booked yet."
      accept [:date, :amount, :description, :counterparty_name, :bank_account_id]
      validate present(:bank_account_id)
    end

    update :update_manual do
      description "Change an expectation; a null field stays as it is. One kept by an automation takes " <>
                    "another date and amount only, and automations no longer change it."

      accept []
      require_atomic? false

      # Arguments instead of accepted attributes: a strict tool schema makes the model send every
      # field, with null for those it leaves alone, and an accepted null would erase them.
      argument :date, :date
      argument :amount, Money
      argument :description, :string
      argument :counterparty_name, :string

      validate absent(:bank_account_id), message: @kept_by_bank
      validate __MODULE__.Validations.EditOfAutomatic, only_when_valid?: true
      change set_attribute(:date, arg(:date), set_when_nil?: false)
      change set_attribute(:amount, arg(:amount), set_when_nil?: false)
      change set_attribute(:description, arg(:description), set_when_nil?: false)
      change set_attribute(:counterparty_name, arg(:counterparty_name), set_when_nil?: false)
      # The forecast may recalculate the row meanwhile.
      change get_and_lock_for_update()
      change __MODULE__.Changes.KeepAutomaticValues
    end

    update :restore_automatic do
      description "Take back a person's edit: the date and amount the automation had set return, and it keeps them again."
      accept []
      require_atomic? false

      validate present(:edited_at),
        message: gettext_noop("Nobody edited this expected transaction, so there is nothing to undo.")

      change __MODULE__.Changes.RestoreAutomaticValues
      # The forecast may have changed since the edit.
      change RecalculateForecasts
    end

    destroy :destroy_manual do
      description "Delete an expectation a person recorded that no bank transaction fulfils."
      require_atomic? false
      validate absent(:bank_account_id), message: @kept_by_bank
      validate __MODULE__.Validations.Manual
      validate __MODULE__.Validations.NotFulfilled
    end

    update :update_forecast do
      description "Recalculate an expectation kept by the tax forecast: its date, amount and description."
      accept [:date, :amount, :description]
    end

    update :follow_correction do
      description "Move the payment of an advance invoice to the amount its corrections leave. An amount a person " <>
                    "gave stays, and taking that edit back returns the corrected one."

      accept []
      argument :amount, Money, allow_nil?: false

      # Decided in the database: a person may edit the expectation meanwhile.
      change atomic_update(:amount, expr(if is_nil(edited_at), do: ^arg(:amount), else: amount))

      change atomic_update(
               :automatic_amount,
               expr(if is_nil(edited_at), do: automatic_amount, else: ^arg(:amount))
             )
    end

    read :list do
      description "List expectations with optional date, fulfilment, tax forecast and bank filters."
      argument :date_from, :date
      argument :date_to, :date
      argument :fulfilled, :boolean

      argument :forecast, :boolean,
        description: "true for the expectations kept by the tax forecast, false for all the others."

      argument :pending_at_bank, :boolean,
        description: "true for the transfers the bank has not booked yet, false for all the others."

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

      prepare build(filter: expr(is_pending_at_bank == ^arg(:pending_at_bank))) do
        where present(:pending_at_bank)
      end
    end

    update :connect_transactions do
      description "Fulfil the expectation with bank transactions that are not matched to anything else."
      primary? true
      require_atomic? false
      change RecordManualMatch
      argument :transaction_ids, {:array, :uuid}, allow_nil?: false

      validate argument_does_not_equal(:transaction_ids, []),
        message: gettext_noop("Select at least one transaction.")

      validate absent(:bank_account_id), message: @kept_by_bank
      change DropRepeatedTransactionIds
      change __MODULE__.Changes.ValidateTransactionAvailability
      change manage_relationship(:transaction_ids, :transactions, type: :append)
    end

    update :disconnect_transactions do
      description "Remove a wrong fulfilment; the transactions become pending again."
      require_atomic? false
      change RecordManualMatch
      change __MODULE__.Changes.RecordWhatWasExpected
      argument :transaction_ids, {:array, :uuid}, allow_nil?: false

      validate argument_does_not_equal(:transaction_ids, []),
        message: gettext_noop("Select at least one transaction.")

      change DropRepeatedTransactionIds
      change manage_relationship(:transaction_ids, :transactions, type: :remove)
    end
  end

  policies do
    # Issuing an invoice paid on issue records its payment, and returning it to a draft withdraws it.
    bypass {SystemActorRole, roles: [:sales_invoice_processor]} do
      authorize_if action_type([:read, :create, :destroy])
    end

    # A correction of an advance invoice changes the payment the bank has not brought yet.
    bypass [{SystemActorRole, roles: [:sales_invoice_processor]}, action(:follow_correction)] do
      authorize_if expr(is_invoice_payment and not is_fulfilled)
    end

    bypass [
      {SystemActorRole, roles: [:invoice_matcher, :analysis_reader, :tax_forecaster]},
      action_type(:read)
    ] do
      authorize_if always()
    end

    # The daily tax forecast adds, recalculates and removes only its own expectations that no bank
    # transaction fulfils and no person edited.
    bypass [{SystemActorRole, roles: [:tax_forecaster]}, action(:create)] do
      authorize_if always()
    end

    bypass [{SystemActorRole, roles: [:tax_forecaster]}, action([:update_forecast, :destroy])] do
      authorize_if expr(not is_nil(forecast_key) and not is_fulfilled and is_nil(edited_at))
    end

    # A synchronization replaces only what the bank reported before as not booked yet.
    bypass [{SystemActorRole, roles: [:bank_sync]}, action(:create_pending_at_bank)] do
      authorize_if always()
    end

    bypass [{SystemActorRole, roles: [:bank_sync]}, action([:read, :destroy])] do
      authorize_if expr(is_pending_at_bank)
    end

    # Only the automations write their expectations.
    policy action([:update_forecast, :follow_correction, :create_pending_at_bank]) do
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
                    "`zus:2026-11:<member id>`: the forecast recalculates it until a bank transaction fulfils it " <>
                    "or a person edits it."
    end

    attribute :edited_at, :utc_datetime do
      public? true

      description "When a person last edited an expectation kept by an automation, which no longer changes it; " <>
                    "null otherwise."
    end

    attribute :automatic_date, :date do
      public? true

      description "The date the automation had set before a person edited the expectation; null when nobody did."
    end

    attribute :automatic_amount, Money do
      public? true

      description "The amount the automation had set before a person edited the expectation; null when nobody did."
    end

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :bank_account, Firmowid.Finances.BankAccount do
      description "The account whose bank has not booked this transfer yet; empty for every other expectation."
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

    calculate :is_automatic,
              :boolean,
              expr(not is_nil(forecast_key) or is_invoice_payment or is_pending_at_bank) do
      description "Whether an automation keeps the expectation, not a person."
    end

    calculate :is_pending_at_bank, :boolean, expr(not is_nil(bank_account_id)) do
      public? true
      description "Whether this is a transfer the bank reports but has not booked yet."
    end

    calculate :is_invoice_payment, :boolean, expr(exists(sales_invoices, true)) do
      description "Whether the expectation is the payment of an invoice paid on issue."
    end

    calculate :transaction_match, :map, TransactionMatch do
      description "How the expectation came to be connected to a transaction; null when the event log does not tell."
      argument :transaction_id, :uuid, allow_nil?: false
    end
  end

  identities do
    identity :unique_forecast_key, [:forecast_key]
  end

  @doc "Why nobody edits, deletes or fulfils a transfer the bank has not booked yet; a msgid."
  @spec kept_by_bank() :: String.t()
  def kept_by_bank, do: @kept_by_bank

  @doc "Whether a person gave another amount than the automation had, so it is exact and not an estimate."
  @spec amount_entered_by_hand?(t()) :: boolean()
  def amount_entered_by_hand?(%{automatic_amount: nil}), do: false

  def amount_entered_by_hand?(expected), do: not Elixir.Money.equal?(expected.amount, expected.automatic_amount)

  @doc "Whether a person said, by an amount of zero, that there is nothing to pay."
  @spec nothing_to_pay?(t()) :: boolean()
  def nothing_to_pay?(expected), do: expected.edited_at != nil and Elixir.Money.zero?(expected.amount)
end
