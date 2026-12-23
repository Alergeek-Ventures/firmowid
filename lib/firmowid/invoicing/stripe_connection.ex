# The primary read serves relationships; `:read_global` and `:fetch_payments` run only from AshOban triggers.
# credo:disable-for-this-file AshCredo.Check.Design.MissingCodeInterface
defmodule Firmowid.Invoicing.StripeConnection do
  @moduledoc """
  The company's Stripe account, whose successful payments Firmowid invoices.

  An admin connects it with a restricted Stripe key that only reads (`Changes.VerifyKey` names
  the permissions) or by installing the Firmowid app (`Firmowid.Invoicing.StripeApp`, with the
  same permissions), and only while the company is connected to KSeF. Every read from Stripe
  takes its key from `Access`, which renews the app's access token. Production takes only a
  live key (`rk_live_`); development and tests also take a test key (`rk_test_`), which then
  works exactly like a live one.

  Every hour `:notify_problems` e-mails the admins the payments and refunds the integration left
  to them since the last e-mail (`Changes.NotifyProblems`).

  Every five minutes `:fetch_payments` reads the `payment_intent.succeeded` and `charge.refunded`
  events since the last check. It records each payment as a `Firmowid.Invoicing.StripePayment`,
  which issues its invoice, and each refund of a recorded payment as a
  `Firmowid.Invoicing.StripeRefund`, which corrects that invoice. Payments from before the
  connection get no invoice. A failed check is remembered with its reason (`:fail_fetch`) until one
  succeeds, so the company sees that Stripe is not read. Disconnecting deletes the key; issued
  invoices and recorded payments and refunds stay. Disconnecting a connection made with the app also
  uninstalls the app from the Stripe account; a connection whose app the company uninstalled in
  Stripe is only removed (`:remove_uninstalled`).
  """

  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    simple_notifiers: [Firmowid.Core.Notifiers.InboxChanged],
    extensions: [AshOban]

  alias AshOban.Checks.AshObanInteraction
  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Invoicing.StripeConnection.Changes.FetchPayments
  alias Firmowid.Invoicing.StripeConnection.Changes.NotifyProblems
  alias Firmowid.Invoicing.StripeConnection.Changes.TakeTokens
  alias Firmowid.Invoicing.StripeConnection.Changes.UninstallApp
  alias Firmowid.Invoicing.StripeConnection.Changes.VerifyKey
  alias Firmowid.Invoicing.Validations.KsefConnected
  alias Firmowid.Ksef.EncryptedBinaryType
  alias Firmowid.Resource

  require Resource

  postgres do
    table "stripe_connections"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
    end
  end

  # The key reads the company's Stripe account, so only the work that uses it may read it.
  field_policies do
    private_fields :include

    field_policy [:api_key, :refresh_token] do
      authorize_if AshObanInteraction
      authorize_if {SystemActorRole, roles: [:stripe_invoicing]}
    end

    field_policy :* do
      authorize_if always()
    end
  end

  oban do
    use_tenant_from_record? true

    triggers do
      trigger :fetch_payments do
        action :fetch_payments
        read_action :read_global
        scheduler_cron "*/5 * * * *"
        # The next run reads the same events again, so a failed one is not retried.
        max_attempts 1
        on_error :fail_fetch
        queue :invoicing

        worker_module_name Firmowid.Invoicing.StripeConnection.Worker.FetchPayments
        scheduler_module_name Firmowid.Invoicing.StripeConnection.Scheduler.FetchPayments
      end

      trigger :notify_problems do
        action :notify_problems
        read_action :read_global

        where expr(
                exists(stripe_payments, status in [:untaxed, :failed] and is_nil(notified_at)) or
                  exists(stripe_refunds, status in [:manual, :failed] and is_nil(notified_at))
              )

        # One e-mail an hour at most, with whatever came up in it.
        scheduler_cron "0 * * * *"
        max_attempts 3
        queue :invoicing

        worker_module_name Firmowid.Invoicing.StripeConnection.Worker.NotifyProblems
        scheduler_module_name Firmowid.Invoicing.StripeConnection.Scheduler.NotifyProblems
      end
    end
  end

  actions do
    defaults [:read]

    read :current do
      description "The organization's Stripe connection, or nil."
      get? true
    end

    read :of_stripe_account do
      description "The connections of a Stripe account in every organization, for Stripe's app events."
      multitenancy :allow_global

      argument :stripe_account_id, :string, allow_nil?: false
      filter expr(stripe_account_id == ^arg(:stripe_account_id))
    end

    read :read_global do
      description "Unscoped read for AshOban schedulers — reads across all organizations."
      multitenancy :allow_global
      pagination keyset?: true
    end

    create :connect do
      description "Connect the company's Stripe account with a restricted key; payments from now on get invoices."
      primary? true
      accept []

      argument :api_key, :string do
        allow_nil? false
        sensitive? true
        description "A restricted Stripe key with the read permissions the page lists."
      end

      # After authorization: the KSeF status is read with the actor's scope, which only an
      # admin's passes.
      validate KsefConnected, before_action?: true
      change VerifyKey
      change set_attribute(:events_since, &DateTime.utc_now/0)
    end

    create :connect_app do
      description "Connect the company's Stripe account by installing the Firmowid app; payments from now on get invoices."
      accept []

      argument :code, :string do
        allow_nil? false
        sensitive? true
        description "The one-time code Stripe sends back after the app is installed."
      end

      validate KsefConnected, before_action?: true
      change TakeTokens
      change set_attribute(:events_since, &DateTime.utc_now/0)
    end

    update :refresh_access do
      description "Renew the app's access token with the refresh token; Stripe replaces both."
      require_atomic? false
      change TakeTokens
    end

    update :set_invoice_consumers do
      description "Choose whether buyers without a tax ID get an invoice; applies to the next payments."
      primary? true
      accept [:invoice_consumers]
    end

    update :set_invoice_kind do
      description "Choose whether payments get a VAT invoice paid on their day or an advance invoice; applies to the next payments."
      accept [:invoice_kind]
    end

    update :fetch_payments do
      description "Record the payments and refunds Stripe reported since the last check."
      require_atomic? false
      change FetchPayments
      change set_attribute(:fetch_error, nil)
      change set_attribute(:fetch_failed_at, nil)
    end

    update :fail_fetch do
      description "Remember why the check of Stripe's payments failed, until one succeeds."
      require_atomic? false
      argument :error, :term, allow_nil?: false

      change set_attribute(:fetch_failed_at, &DateTime.utc_now/0),
        where: [absent(:fetch_failed_at)]

      change {Firmowid.Invoicing.Changes.SetFailureReason, attribute: :fetch_error}
    end

    update :notify_problems do
      description "Tell the admins about the payments and refunds left to them since the last e-mail."
      require_atomic? false
      change NotifyProblems
    end

    destroy :disconnect do
      description "Disconnect Stripe, delete its key and uninstall the Firmowid app. Issued invoices stay."
      primary? true
      require_atomic? false
      change UninstallApp
    end

    destroy :remove_uninstalled do
      description "Remove the connection after the company uninstalled the Firmowid app in Stripe."
    end
  end

  policies do
    bypass AshObanInteraction do
      authorize_if always()
    end

    bypass [{SystemActorRole, roles: [:stripe_invoicing]}, action_type(:read)] do
      authorize_if always()
    end

    # Renewing the app's token, and removing a connection whose app the company uninstalled.
    bypass [
      {SystemActorRole, roles: [:stripe_invoicing]},
      action([:refresh_access, :remove_uninstalled])
    ] do
      authorize_if always()
    end

    policy always() do
      authorize_if {ActorRole, role: :admin}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :api_key, EncryptedBinaryType do
      allow_nil? false
      sensitive? true
      description "The restricted Stripe key, or the app's current access token, encrypted."
    end

    attribute :refresh_token, EncryptedBinaryType do
      sensitive? true

      description "The app's refresh token, encrypted; nil for a connection with a restricted key."
    end

    attribute :api_key_expires_at, :utc_datetime do
      description "When the app's access token in `api_key` stops working."
    end

    attribute :stripe_account_id, :string do
      public? true
      description "The Stripe account that installed the app."
    end

    attribute :invoice_consumers, :boolean do
      allow_nil? false
      default true
      public? true
      description "Whether a buyer without a tax ID gets an invoice as a private person."
    end

    attribute :invoice_kind, :atom do
      allow_nil? false
      default :vat
      public? true
      constraints one_of: [:vat, :advance]

      description "Whether a payment's invoice is a VAT invoice paid on the day of the payment, or an " <>
                    "advance invoice (KSeF ZAL) documenting that payment before the sale."
    end

    attribute :events_since, :utc_datetime do
      allow_nil? false
      public? true
      description "Payments Stripe reported from this moment on are still to be read."
    end

    attribute :fetch_error, :string do
      public? true
      description "Why the checks of Stripe's payments fail; nil once one succeeds."
    end

    attribute :fetch_failed_at, :utc_datetime do
      public? true
      description "When the checks of Stripe's payments began to fail."
    end

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    has_many :stripe_payments, Firmowid.Invoicing.StripePayment do
      source_attribute :organization_id
      destination_attribute :organization_id
    end

    has_many :stripe_refunds, Firmowid.Invoicing.StripeRefund do
      source_attribute :organization_id
      destination_attribute :organization_id
    end
  end

  identities do
    identity :unique_organization, [:organization_id]
  end
end
