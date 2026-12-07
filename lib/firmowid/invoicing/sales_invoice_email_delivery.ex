defmodule Firmowid.Invoicing.SalesInvoiceEmailDelivery do
  @moduledoc "Persists sales invoice email delivery outcomes and supports organization cleanup."

  use Ash.Resource,
    otp_app: :firmowid,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.IsSystemActor
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Resource

  require Resource

  postgres do
    table "sales_invoice_email_deliveries"
    repo Firmowid.Repo

    references do
      reference :sales_invoice_third_party, on_delete: :nilify
    end

    custom_indexes do
      index [:organization_id, :sales_invoice_id]
    end
  end

  code_interface do
    define :destroy, action: :destroy
    define :read, action: :read
    define :list, action: :list
    define :record_delivery, action: :record_delivery
  end

  actions do
    defaults [:read]

    destroy :destroy do
      description "Delete a sales invoice email delivery outcome."
      primary? true
    end

    read :list do
      description "List email delivery outcomes with optional invoice, type and status filters."
      argument :sales_invoice_id, :uuid

      argument :delivery_type, :atom do
        constraints one_of: [:basic, :reminder, :invoice_correction]
      end

      argument :status, :atom do
        constraints one_of: [:sent, :failed]
      end

      prepare build(filter: expr(sales_invoice_id == ^arg(:sales_invoice_id))) do
        where present(:sales_invoice_id)
      end

      prepare build(filter: expr(delivery_type == ^arg(:delivery_type))) do
        where present(:delivery_type)
      end

      prepare build(filter: expr(status == ^arg(:status))) do
        where present(:status)
      end
    end

    create :record_delivery do
      description "Persist a sales invoice email delivery outcome."

      accept [
        :sales_invoice_id,
        :sales_invoice_third_party_id,
        :delivery_type,
        :status,
        :recipient_email,
        :resend_email_id,
        :error_message,
        :sent_at,
        :failed_at
      ]
    end

    action :enqueue_for_sales_invoice, :atom do
      description "Enqueue a sales invoice email delivery job."

      argument :sales_invoice_id, :uuid_v7, allow_nil?: false

      argument :delivery_type, :atom,
        allow_nil?: false,
        constraints: [one_of: [:basic, :reminder, :invoice_correction]]

      argument :third_party_id, :uuid_v7, description: "The third party to e-mail instead of the buyer."

      run Firmowid.Invoicing.Actions.EnqueueSalesInvoiceEmail
    end
  end

  policies do
    bypass [
      {SystemActorRole, roles: [:organization_cleanup]},
      action([:read, :list, :destroy])
    ] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    # sales_invoice_processor: full access for background email jobs
    bypass {SystemActorRole, roles: [:sales_invoice_processor]} do
      authorize_if action_type(:read)
      authorize_if action(:record_delivery)
      authorize_if action(:enqueue_for_sales_invoice)
    end

    # Allowed when loading through a SalesInvoice relationship.
    # Covers timeline rendering in the UI — users never read deliveries directly.
    policy accessing_from(SalesInvoice, :email_deliveries) do
      authorize_if always()
    end

    # A payment reminder tells that the invoice was overdue, which this role does not see.
    policy [
      accessing_from(SalesInvoice, :email_deliveries),
      {ActorRole, role: :sales_invoicing}
    ] do
      forbid_if expr(delivery_type == :reminder)
      authorize_if always()
    end

    # Other system actors: explicitly denied
    policy IsSystemActor do
      forbid_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :delivery_type, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:basic, :reminder, :invoice_correction]]

    attribute :status, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:sent, :failed]]

    attribute :recipient_email, :string, public?: true
    attribute :resend_email_id, :string, public?: true
    attribute :error_message, :string, public?: true
    attribute :sent_at, :utc_datetime, public?: true
    attribute :failed_at, :utc_datetime, public?: true

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :sales_invoice, SalesInvoice do
      allow_nil? false
      attribute_writable? true
    end

    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    # The third party the e-mail went to; nil for the buyer.
    belongs_to :sales_invoice_third_party, Firmowid.Invoicing.SalesInvoiceThirdParty do
      allow_nil? true
      public? true
      attribute_writable? true
    end
  end
end
