defmodule Firmowid.Invoicing.SalesInvoiceKsefSubmission do
  @moduledoc """
  One finished attempt to send a sales invoice to KSeF: when it was sent, how it ended and
  what KSeF answered.

  `Firmowid.Ksef.Workers.SubmissionWorker` records an attempt where it ends, so the reason of
  a rejection outlives the worker's job. An attempt in progress has no record: its job tells it.

  KSeF's refusal is kept in KSeF's own words; `Firmowid.Ksef.SubmissionFailure` reads it from
  the worker's error and words it for the user.

  A correction KSeF did not accept is deleted, but its attempts stay with the invoice it
  corrected, without a `sales_invoice_id`. `submitted_invoice_id` still tells which one it was.

  `emailed_at` marks the failed attempt the company got an e-mail about, so that the later failures
  of the same invoice send no other one (`Firmowid.Ksef.Workers.UnsentInvoiceEmailWorker`).
  """

  use Ash.Resource,
    otp_app: :firmowid,
    domain: Firmowid.Invoicing,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.IsSystemActor
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Resource

  require Resource

  postgres do
    table "sales_invoice_ksef_submissions"
    repo Firmowid.Repo

    references do
      reference :sales_invoice, on_delete: :nilify
      reference :corrected_invoice, on_delete: :nilify
    end

    custom_indexes do
      index [:corrected_invoice_id], all_tenants?: true
      index [:submitted_invoice_id], all_tenants?: true
    end
  end

  code_interface do
    define :read, action: :read
    define :list, action: :list
    define :record, action: :record
    define :mark_emailed, action: :mark_emailed
    define :destroy, action: :destroy
  end

  actions do
    defaults [:read]

    read :list do
      description "List finished attempts to send invoices to KSeF, oldest first."
      prepare build(sort: [submitted_at: :asc])
    end

    create :record do
      description "Record how an attempt ended. Checking the same KSeF session again updates its record."

      accept [
        :submitted_invoice_id,
        :sales_invoice_id,
        :corrected_invoice_id,
        :invoice_number,
        :buyer_name,
        :session_reference,
        :submitted_at,
        :finished_at,
        :outcome,
        :cause,
        :will_retry,
        :error_code,
        :error_description,
        :error_details,
        :duplicate_of_ksef_number
      ]

      upsert? true
      upsert_identity :unique_attempt

      upsert_fields [
        :finished_at,
        :outcome,
        :cause,
        :will_retry,
        :error_code,
        :error_description,
        :error_details,
        :duplicate_of_ksef_number,
        :updated_at
      ]
    end

    update :mark_emailed do
      description "Record that the company got the e-mail about this failed attempt."
      accept []
      change set_attribute(:emailed_at, &DateTime.utc_now/0)
    end

    destroy :destroy do
      description "Delete a recorded attempt with its organization."
      primary? true
    end
  end

  policies do
    bypass [
      {SystemActorRole, roles: [:organization_cleanup]},
      action([:read, :list, :destroy])
    ] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    bypass {SystemActorRole, roles: [:sales_invoice_processor]} do
      authorize_if action([:read, :list, :record, :mark_emailed])
    end

    # Whoever reads an invoice reads its attempts, always through the invoice.
    policy accessing_from(SalesInvoice, :ksef_submissions) do
      authorize_if always()
    end

    policy accessing_from(SalesInvoice, :deleted_correction_ksef_submissions) do
      authorize_if always()
    end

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

    # The invoice's id without a reference to it, so it outlives a deleted correction.
    attribute :submitted_invoice_id, :uuid

    # The number the invoice was sent under; KSeF's refusal takes it away from the invoice.
    attribute :invoice_number, :string, public?: true

    # Whom the document sent named, which a draft may change since; empty in older records.
    attribute :buyer_name, :string
    attribute :session_reference, :string, public?: true
    attribute :submitted_at, :utc_datetime_usec, allow_nil?: false, public?: true
    attribute :finished_at, :utc_datetime_usec, allow_nil?: false, public?: true

    # Rejected when KSeF refused the document, failed when it was not processed for another reason.
    attribute :outcome, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:accepted, :rejected, :failed]]

    # Whether Firmowid sends the invoice again by itself.
    attribute :will_retry, :boolean, allow_nil?: false, default: false, public?: true

    # What stopped a failed attempt (`Firmowid.Ksef.SubmissionFailure`); empty in older records.
    attribute :cause, :atom, constraints: [one_of: [:invoice, :permissions, :connection, :ksef, :firmowid]]

    attribute :emailed_at, :utc_datetime_usec

    attribute :error_code, :integer, public?: true
    attribute :error_description, :string, public?: true

    attribute :error_details, {:array, :string},
      allow_nil?: false,
      default: [],
      public?: true

    attribute :duplicate_of_ksef_number, :string, public?: true

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :sales_invoice, SalesInvoice do
      allow_nil? true
      public? true
      attribute_writable? true
    end

    # Set on an attempt to send a correction.
    belongs_to :corrected_invoice, SalesInvoice do
      allow_nil? true
      public? true
      attribute_writable? true
    end

    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end
  end

  identities do
    # Every attempt opens its own session; one that failed before has none and is always added.
    identity :unique_attempt, [:sales_invoice_id, :session_reference], all_tenants?: true
  end
end
