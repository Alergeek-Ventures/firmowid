defmodule Firmowid.Invoicing.SalesInvoiceEmailRequest do
  @moduledoc """
  An e-mail with a sales invoice that a member asked for, and who asked.

  It is written together with the queued e-mail, so it also counts one that is still waiting or that
  failed. `Firmowid.Invoicing.SalesInvoice.EmailRequestLimits` counts these records; the e-mails
  Firmowid sends by itself have none.
  """
  use Ash.Resource,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Resource

  require Resource

  postgres do
    table "sales_invoice_email_requests"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      # The company's limit counts the e-mail also after its invoice or the person is gone.
      reference :sales_invoice, on_delete: :nilify
      reference :requested_by, on_delete: :nilify
    end

    custom_indexes do
      index [:organization_id, :inserted_at]
      index [:sales_invoice_id]
      index [:requested_by_id]
    end
  end

  code_interface do
    define :list_counted, action: :list_counted, args: [:sales_invoice_id, :since]
    define :create, action: :create
  end

  actions do
    read :list_counted do
      description "List every request for the invoice and the company's requests after a time, newest first."
      argument :sales_invoice_id, :uuid_v7, allow_nil?: false
      argument :since, :utc_datetime, allow_nil?: false
      filter expr(sales_invoice_id == ^arg(:sales_invoice_id) or inserted_at > ^arg(:since))
      prepare build(sort: [inserted_at: :desc, id: :desc])
    end

    create :create do
      description "Record that a member asked to e-mail the invoice."
      primary? true
      accept [:sales_invoice_id, :requested_by_id]
    end
  end

  policies do
    policy action_type([:read, :create]) do
      authorize_if {SystemActorRole, roles: [:sales_invoice_processor]}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :sales_invoice, SalesInvoice do
      allow_nil? true
      attribute_writable? true
    end

    belongs_to :requested_by, Firmowid.Core.User do
      allow_nil? true
      attribute_writable? true
    end
  end
end
