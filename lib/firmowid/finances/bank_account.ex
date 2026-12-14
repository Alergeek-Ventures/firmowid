defmodule Firmowid.Finances.BankAccount do
  @moduledoc """
  Bank accounts synced from GoCardless or created manually.

  Uses AshEvents to track sync history. Sync status is derived via unrelated
  aggregates on the Event resource:
  - `has_successful_sync?` — exists aggregate, true if any sync succeeded
  - `broken?` — expression calculation over `latest_sync_action` first aggregate

  Uses AshOban for periodic transaction sync from GoCardless.
  """
  use Ash.Resource,
    simple_notifiers: [Firmowid.Core.Notifiers.InboxChanged],
    domain: Firmowid.Finances,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshEvents.Events, AshOban]

  use Gettext, backend: Firmowid.Gettext

  alias Elixir.Firmowid.Finances.BankAccount
  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Events.Event
  alias Firmowid.Resource
  alias Firmowid.Taxes.Changes.RecalculateForecasts

  require Resource

  postgres do
    table "bank_accounts"
    repo Firmowid.Repo

    # The partial unique index has its own name; mapping the identity to it lets
    # AshPostgres turn its constraint error into Ash.Error.Invalid.
    identity_index_names unique_default_per_currency: "bank_accounts_organization_id_currency_is_default_index"

    identity_wheres_to_sql unique_default_per_currency: "is_default = true"
  end

  events do
    # Tracks action events only to derive the sync status, never to replay them.
    event_log Event
    only_actions [:sync_from_gocardless, :mark_sync_failed]
  end

  oban do
    use_tenant_from_record? true

    triggers do
      trigger :sync_transactions do
        action :sync_from_gocardless
        read_action :read_global_for_sync
        where expr(syncable?)
        scheduler_cron "0 12 */2 * *"
        max_attempts 5
        on_error :mark_sync_failed
        queue :bank_data

        worker_module_name Firmowid.Finances.BankAccount.Worker.SyncTransactions
        scheduler_module_name Firmowid.Finances.BankAccount.Scheduler.SyncTransactions
      end
    end
  end

  code_interface do
    define :sync_from_gocardless, action: :sync_from_gocardless
    define :mark_sync_failed, action: :mark_sync_failed
  end

  actions do
    defaults [:destroy]

    read :read do
      description "List bank accounts for the current organization."
      primary? true

      # Required for AshOban trigger support
      pagination do
        required? false
        offset? true
        keyset? true
      end
    end

    create :sync_from_bank do
      description "Create or upsert a bank account discovered through GoCardless sync."
      # :name is accepted for initial insert but not in upsert_fields —
      # on conflict, user-set name is preserved.
      accept [
        :iban,
        :gocardless_id,
        :institution_id,
        :institution_name,
        :owner_name,
        :currency,
        :name,
        :requisition_id
      ]

      upsert? true
      upsert_identity :unique_iban_currency

      upsert_fields [
        :gocardless_id,
        :institution_id,
        :institution_name,
        :owner_name,
        :currency,
        :requisition_id
      ]

      change update_change(:iban, &normalize_iban/1)
      change update_change(:currency, &normalize_currency/1)

      validate match(:iban, ~r/.+/),
        message: gettext_noop("IBAN is required"),
        before_action?: true

      validate match(:currency, ~r/^[A-Z]{3}$/),
        message: gettext_noop("Invalid currency code"),
        before_action?: true
    end

    create :create_manual do
      description "Create a manually managed bank account."
      primary? true
      accept [:iban, :name, :currency, :is_default, :owner_name]

      change update_change(:iban, &normalize_iban/1)
      change update_change(:currency, &normalize_currency/1)

      validate match(:iban, ~r/.+/),
        message: gettext_noop("IBAN is required"),
        before_action?: true

      validate match(:currency, ~r/^[A-Z]{3}$/),
        message: gettext_noop("Invalid currency code"),
        before_action?: true

      change set_attribute(:institution_name, "Manual")
      change set_attribute(:gocardless_id, nil)
      change set_attribute(:institution_id, nil)
      change set_attribute(:requisition_id, nil)
    end

    update :update do
      description "Update editable bank account settings."
      primary? true
      require_atomic? false
      accept [:name, :is_default]

      change Firmowid.Finances.Changes.ResetCurrencyDefaults,
        where: [changing(:is_default), attribute_equals(:is_default, true)]
    end

    update :clear_default do
      description "Clear the default flag for this bank account."
      require_atomic? false
      accept []
      change set_attribute(:is_default, false)
    end

    read :read_global_for_sync do
      description "Cross-org read for background sync workers."
      multitenancy :allow_global
      filter expr(syncable?)

      pagination do
        required? false
        keyset? true
      end
    end

    update :suspend_by_plan do
      description "Stop synchronizing the account because it is above the plan limit; its history stays."
      accept []
      change set_attribute(:suspended_by_plan_at, &DateTime.utc_now/0)
    end

    update :restore_from_plan do
      description "Synchronize again an account the plan limit stopped."
      accept []
      change set_attribute(:suspended_by_plan_at, nil)
    end

    update :sync_from_gocardless do
      require_atomic? false

      description """
      Syncs transactions from GoCardless for this bank account.
      Triggered by AshOban scheduler every 2 days.
      """

      change Firmowid.Finances.Changes.SyncTransactions
      change RecalculateForecasts

      emit Firmowid.Finances.Signals, :bank_account_synced, fields: [bank_account_id: :id]
    end

    update :mark_sync_failed do
      require_atomic? false

      description """
      on_error handler for sync_from_gocardless.
      Called when sync exhausts all retry attempts.
      """

      # AshEvents logs the action itself; `broken?` derives the status from that log.
    end
  end

  policies do
    bypass AshOban.Checks.AshObanInteraction do
      authorize_if always()
    end

    # invoice_matcher, cost_invoice_processor, billing_snapshotter,
    # analysis_classifier, tax_forecaster, guidance_mailer and support_request: read-only access
    bypass {SystemActorRole,
            roles: [
              :invoice_matcher,
              :cost_invoice_processor,
              :billing_snapshotter,
              :analysis_classifier,
              :tax_forecaster,
              :guidance_mailer,
              :support_request
            ]} do
      authorize_if action(:read)
    end

    bypass action([:read, :suspend_by_plan, :restore_from_plan]) do
      authorize_if expr(^actor(:role) == :plan_limits and organization_id == ^actor(:org_id))
    end

    bypass {SystemActorRole, roles: [:bank_sync]} do
      authorize_if action(:sync_from_bank)
    end

    policy action(:read_global_for_sync) do
      forbid_if always()
    end

    # :invoicing and :accountant: read-only. :sales_invoicing reads the accounts it prints on
    # its invoices; the transactions behind them stay forbidden by their own policies.
    policy action(:read) do
      authorize_if {Firmowid.Checks.AtLeastRole, role: :invoicing}
      authorize_if {ActorRole, role: :sales_invoicing}
    end

    # User-facing writes: admin only. An admin switches accounts off when
    # choosing what stays within the plan; only the plan limits actor turns
    # them back on.
    policy action([:create_manual, :update, :clear_default, :destroy, :suspend_by_plan]) do
      authorize_if {ActorRole, role: :admin}
    end

    policy action(:sync_from_bank) do
      forbid_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :iban, :string, public?: true, allow_nil?: false
    attribute :gocardless_id, :string, public?: true
    attribute :institution_id, :string, public?: true
    attribute :institution_name, :string, public?: true
    attribute :owner_name, :string, public?: true
    attribute :currency, :string, public?: true, allow_nil?: false
    attribute :name, :string, public?: true
    attribute :is_default, :boolean, public?: true, default: false

    # Set while the plan limit stops the synchronization; a higher plan resumes it.
    attribute :suspended_by_plan_at, :utc_datetime_usec, public?: true

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :requisition, Firmowid.Finances.Requisition do
      allow_nil? true
      attribute_writable? true

      description "The requisition that created this bank account (GoCardless-linked accounts only)."
    end

    has_many :transactions, Firmowid.Finances.Transaction
  end

  calculations do
    calculate :syncable?,
              :boolean,
              expr(
                not is_nil(gocardless_id) and is_nil(suspended_by_plan_at) and
                  (is_nil(requisition_id) or
                     exists(requisition, status == :accepted and is_nil(remote_deleted_at)))
              )

    calculate :broken?, :boolean, expr(latest_sync_action == :mark_sync_failed) do
      public? true
      description "True if the most recent sync failed permanently."
    end

    calculate :sync_stopped?,
              :boolean,
              expr(
                cond do
                  is_nil(gocardless_id) -> false
                  exists(requisition, status in [:rejected, :expired]) or broken? -> true
                  true -> false
                end
              )
  end

  aggregates do
    exists :has_successful_sync?, Event do
      filter expr(
               record_id == parent(id) and
                 resource == BankAccount and
                 action == :sync_from_gocardless
             )

      public? true
      description "True if at least one sync has succeeded."
    end

    first :latest_sync_action, Event, :action do
      filter expr(
               record_id == parent(id) and
                 resource == BankAccount and
                 action in [:sync_from_gocardless, :mark_sync_failed]
             )

      sort occurred_at: :desc
      description "The action name of the most recent sync-related event."
    end

    first :latest_successful_sync_at, Event, :occurred_at do
      filter expr(
               record_id == parent(id) and
                 resource == BankAccount and
                 action == :sync_from_gocardless
             )

      sort occurred_at: :desc
      public? true
      description "Timestamp of the latest successful synchronization."
    end
  end

  identities do
    identity :unique_iban_currency, [:iban, :currency]

    # Partial unique index: only one default account per currency per org.
    # The DB index is `bank_accounts_organization_id_currency_is_default_index`
    # (created in migration 20250117142507), mapped via `identity_index_names` above.
    identity :unique_default_per_currency, [:currency] do
      where expr(is_default == true)
    end
  end

  @doc """
  Removes all Unicode whitespace from an IBAN and uppercases the result.
  """
  @spec normalize_iban(String.t() | nil) :: String.t() | nil
  def normalize_iban(nil), do: nil

  def normalize_iban(value) do
    value
    |> to_string()
    |> String.replace(~r/\p{White_Space}/u, "")
    |> String.upcase()
  end

  @doc """
  Trims surrounding whitespace from a currency code and uppercases it.
  """
  @spec normalize_currency(String.t() | nil) :: String.t() | nil
  def normalize_currency(nil), do: nil

  def normalize_currency(value) do
    value
    |> to_string()
    |> String.trim()
    |> String.upcase()
  end
end
