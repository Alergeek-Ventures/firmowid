defmodule Firmowid.Invoicing.KsefInvoiceDigest do
  @moduledoc """
  Persisted digest of KSeF cost invoices created in Firmowid.
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  alias AshOban.Checks.AshObanInteraction
  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Invoicing.Actions.CreateScheduledKsefInvoiceDigests
  alias Firmowid.Invoicing.Changes.SendKsefInvoiceDigest
  alias Firmowid.Invoicing.Changes.VerifyKsefInvoiceDigestCreate
  alias Firmowid.Invoicing.KsefInvoiceDigestItem
  alias Firmowid.Resource

  require Resource

  postgres do
    table "ksef_invoice_digests"
    repo Firmowid.Repo
  end

  oban do
    use_tenant_from_record? true

    scheduled_actions do
      schedule :create_scheduled_digests, "0 9,15 * * 1-5" do
        action :create_scheduled_digests
        queue :default
        worker_module_name Firmowid.Invoicing.KsefInvoiceDigest.Worker.CreateScheduledDigests
      end
    end

    triggers do
      trigger :send_digest do
        action :send_digest
        read_action :read_global
        worker_read_action :read_for_delivery
        where expr(is_nil(delivered_at))
        scheduler_cron false
        max_attempts 3
        queue :default

        worker_module_name Firmowid.Invoicing.KsefInvoiceDigest.Worker.SendDigest
        scheduler_module_name Firmowid.Invoicing.KsefInvoiceDigest.Scheduler.SendDigest
      end
    end
  end

  code_interface do
    define :destroy, action: :destroy
    define :read, action: :read
    define :list, action: :list
    define :read_global, action: :read_global
    define :read_for_delivery, action: :read_for_delivery
    define :create_digest, action: :create_digest
    define :create_scheduled_digests, action: :create_scheduled_digests
    define :send_digest, action: :send_digest
  end

  actions do
    defaults [:read]

    destroy :destroy do
      description "Delete a KSeF invoice digest."
      primary? true
    end

    read :list do
      description "List KSeF invoice digests with optional ID and delivery filters."
      argument :ids, {:array, :uuid}
      argument :delivered?, :boolean

      prepare build(filter: expr(id in ^arg(:ids))) do
        where present(:ids)
      end

      prepare build(filter: expr(is_nil(delivered_at))) do
        where argument_equals(:delivered?, false)
      end

      prepare build(filter: expr(not is_nil(delivered_at))) do
        where argument_equals(:delivered?, true)
      end
    end

    read :read_global do
      description "Unscoped read for AshOban digest delivery."
      multitenancy :allow_global
      pagination keyset?: true
    end

    read :read_for_delivery do
      description "Load a digest with all data required for email delivery."

      prepare build(
                load: [
                  :cost_invoices,
                  organization: [:ksef_invoice_emails?, :welcome_period_ends_at]
                ]
              )
    end

    create :create_digest do
      description "Create a KSeF digest from a set of cost invoices."
      accept []

      argument :cost_invoice_ids, {:array, :uuid}, allow_nil?: false

      change manage_relationship(:cost_invoice_ids, :cost_invoices,
               type: :append,
               value_is_key: :id
             )

      change VerifyKsefInvoiceDigestCreate
    end

    update :send_digest do
      description "Send a prepared KSeF digest to recipient admins."
      require_atomic? false
      accept []
      argument :admin_user_ids, {:array, :uuid}
      change SendKsefInvoiceDigest
    end

    action :create_scheduled_digests, :integer do
      description "Builds KSeF cost-invoice digests for all currently eligible undigested invoices."
      argument :organization_ids, {:array, :uuid}
      argument :enqueue_send?, :boolean, allow_nil?: false, default: true
      run CreateScheduledKsefInvoiceDigests
    end
  end

  policies do
    bypass [
      {SystemActorRole, roles: [:organization_cleanup]},
      action([:read, :list, :destroy])
    ] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    policy action_type(:read) do
      authorize_if {ActorRole, role: :admin}
      authorize_if {Firmowid.Checks.AtLeastRole, role: :accountant}
      authorize_if {SystemActorRole, roles: [:ksef_digest]}
    end

    policy action(:create_scheduled_digests) do
      authorize_if AshObanInteraction
      authorize_if {SystemActorRole, roles: [:ksef_digest]}
    end

    policy action([:read_for_delivery, :create_digest, :send_digest]) do
      authorize_if {SystemActorRole, roles: [:ksef_digest]}
    end

    policy action(:read_global) do
      authorize_if {SystemActorRole, roles: [:ksef_digest]}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :delivered_at, :utc_datetime, public?: true

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    has_many :digest_items, KsefInvoiceDigestItem do
      source_attribute :id
      destination_attribute :digest_id
    end

    many_to_many :cost_invoices, Firmowid.Invoicing.CostInvoice do
      through KsefInvoiceDigestItem
      could_be_related_at_creation? true
      source_attribute_on_join_resource :digest_id
      destination_attribute_on_join_resource :cost_invoice_id
    end
  end

  aggregates do
    count :invoice_count, :digest_items
  end
end
