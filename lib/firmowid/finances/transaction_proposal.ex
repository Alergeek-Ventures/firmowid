defmodule Firmowid.Finances.TransactionProposal do
  @moduledoc """
  The answer Firmowid proposes for a transfer that waits for one: it pays this invoice, it is a
  payout, a tax or a move between own accounts, no invoice will come, or the invoice is missing.
  The one place the inbox, the assistant and connected AI apps read such answers from.

  A proposal changes nothing by itself. A person applies it, with their own rights, through the
  actions of the transfer and the invoice, and can undo everything applied together (`batch_id`).

  A transfer has one current proposal. `fingerprint` names what is proposed and the bank data it was
  proposed for, so proposing the same again changes nothing, and one a person rejected does not come
  back until the bank sends the transfer with other data. Nor does one a person applied and then took
  back on the transfer's page: that rejects it, unlike undoing the batch. Another answer takes the row over under a new
  id: whoever applies a proposal by its id applies the one they saw.

  That a transfer is a payout, and why Firmowid thinks so, is shown to administrators only. Others
  get no sign that such a proposal exists.
  """
  use Ash.Resource,
    domain: Firmowid.Finances,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Finances.Transaction
  alias Firmowid.Resource

  require Resource

  @invoice_ids [:cost_invoice_id, :sales_invoice_id]

  postgres do
    table "transaction_proposals"
    repo Firmowid.Repo

    references do
      reference :organization, on_delete: :delete
      reference :transaction, match_tenant?: true, on_delete: :delete
      reference :cost_invoice, match_tenant?: true, on_delete: :delete
      reference :sales_invoice, match_tenant?: true, on_delete: :delete
      reference :salary_member, match_tenant?: true, on_delete: {:nilify, [:salary_member_id]}
    end

    custom_indexes do
      index [:batch_id]
      # Deleting an invoice looks its proposals up without the organization.
      index [:cost_invoice_id], all_tenants?: true
      index [:sales_invoice_id], all_tenants?: true
    end
  end

  actions do
    defaults [:read]

    read :list do
      description "List proposals. A pending one whose transfer was settled another way is left out."

      argument :ids, {:array, :uuid}
      argument :state, :atom, constraints: [one_of: [:pending, :applied, :rejected, :withdrawn]]
      argument :batch_id, :uuid, description: "Only the proposals applied together in this batch."

      filter expr(state != :pending or transaction.reconciliation_status == :pending)

      prepare build(filter: expr(id in ^arg(:ids))) do
        where present(:ids)
      end

      prepare build(filter: expr(state == ^arg(:state))) do
        where present(:state)
      end

      prepare build(filter: expr(batch_id == ^arg(:batch_id))) do
        where present(:batch_id)
      end
    end

    create :propose do
      description "Propose an answer for a transfer, unless it is proposed already or a person rejected it."
      accept [:kind, :reason | @invoice_ids]

      argument :transaction, :struct,
        allow_nil?: false,
        constraints: [instance_of: Transaction],
        description: "The transfer as it was judged."

      validate present(@invoice_ids, exactly: 1), where: attribute_equals(:kind, :connect_invoice)
      validate absent(@invoice_ids), where: attribute_does_not_equal(:kind, :connect_invoice)

      # Others than administrators see every kind but a salary, with its reason.
      validate attribute_equals(:kind, :salary), where: attribute_equals(:reason, :payout_account)

      change __MODULE__.Changes.DescribeTransfer

      upsert? true
      upsert_identity :unique_transaction
      # What is proposed or rejected already is no error: the row comes back as it is.
      return_skipped_upsert? true

      upsert_fields [
        :id,
        :kind,
        :reason,
        :cost_invoice_id,
        :sales_invoice_id,
        :fingerprint,
        :state,
        :batch_id,
        :salary_member_id,
        :salary_month,
        :updated_at
      ]

      upsert_condition expr(
                         (state == :withdrawn or fingerprint != upsert_conflict(:fingerprint)) and
                           not has(rejected_fingerprints, upsert_conflict(:fingerprint))
                       )
    end

    update :withdraw do
      description "Take back a pending proposal that no longer holds. Proposing it again brings it back."
      accept []
      change filter(expr(state == :pending))
      change set_attribute(:state, :withdrawn)
    end

    update :apply do
      description "Give the transfer the proposed answer, as the person could by hand."
      accept []
      require_atomic? false
      argument :batch_id, :uuid, allow_nil?: false
      change {__MODULE__.Changes.SettleTransfer, operation: :apply}
    end

    update :undo do
      description "Take an applied answer back from the transfer, unless somebody changed it since."
      accept []
      require_atomic? false
      change {__MODULE__.Changes.SettleTransfer, operation: :undo}
    end

    update :reject do
      primary? true

      description "Say that the proposed answer is wrong. It does not come back while the bank data stays the same."

      accept []
      require_atomic? false
      change __MODULE__.Changes.Reject
    end

    action :apply_many, :map do
      description "Apply pending proposals together, each on its own: those whose transfer was settled meanwhile stay."

      constraints fields: [
                    batch_id: [
                      type: :uuid,
                      description: "Undoes all of them together; null when none was applied."
                    ],
                    applied: [type: :integer, allow_nil?: false],
                    left_as_is: [
                      type: {:array, :uuid},
                      allow_nil?: false,
                      description: "The proposals that could not be applied, as they no longer hold."
                    ]
                  ]

      argument :ids, {:array, :uuid},
        allow_nil?: false,
        constraints: [min_length: 1, max_length: 1000]

      run __MODULE__.Actions.ApplyMany
    end

    action :undo_batch, :map do
      description "Undo every proposal applied in the batch. A transfer somebody changed since stays as it is."

      constraints fields: [
                    undone: [type: :integer, allow_nil?: false],
                    left_as_is: [type: {:array, :uuid}, allow_nil?: false]
                  ]

      argument :batch_id, :uuid, allow_nil?: false

      run __MODULE__.Actions.UndoBatch
    end
  end

  policies do
    # The matching program proposes what it found and takes it back. It never applies anything.
    bypass {SystemActorRole, roles: [:invoice_matcher]} do
      authorize_if action([:read, :list, :propose, :withdraw])
    end

    policy Firmowid.Checks.IsSystemActor do
      forbid_if always()
    end

    # Those who may skip a transfer and link it to an invoice. Salaries are for administrators.
    policy action([:read, :list, :apply, :undo, :reject]) do
      authorize_if {ActorRole, role: :admin}
      forbid_unless {AtLeastRole, role: :accountant}
      authorize_if expr(kind != :salary)
    end

    # Both read and change the proposals as the person who runs them.
    policy action([:apply_many, :undo_batch]) do
      authorize_if {AtLeastRole, role: :accountant}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :kind, :atom do
      allow_nil? false
      public? true

      constraints one_of: [
                    :connect_invoice,
                    :salary,
                    :tax,
                    :own_transfer,
                    :no_invoice,
                    :missing_invoice
                  ]

      description "The proposed answer. missing_invoice says that the invoice has to be found, so it cannot be applied."
    end

    attribute :reason, :atom do
      allow_nil? false
      public? true

      constraints one_of: [
                    :invoice_match,
                    :payout_account,
                    :public_levy,
                    :own_account,
                    :payee_history
                  ]

      description "What tells so: the invoice matching, the account of a team member, of a tax or ZUS, or of the " <>
                    "company itself, or earlier transfers to the same payee."
    end

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :pending
      constraints one_of: [:pending, :applied, :rejected, :withdrawn]
    end

    attribute :batch_id, :uuid do
      public? true
      description "The proposals applied together share it."
    end

    attribute :fingerprint, :string, allow_nil?: false

    attribute :rejected_fingerprints, {:array, :string} do
      allow_nil? false
      default []

      description "Every answer a person rejected for this transfer, also those another one replaced."
    end

    attribute :salary_month, :date,
      description: "With salary_member, the salary that applying linked, so that undoing leaves a later change alone."

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization, allow_nil?: false

    belongs_to :transaction, Transaction do
      allow_nil? false
      public? true
    end

    belongs_to :cost_invoice, Firmowid.Invoicing.CostInvoice, allow_nil?: true, public?: true
    belongs_to :sales_invoice, Firmowid.Invoicing.SalesInvoice, allow_nil?: true, public?: true
    belongs_to :salary_member, Firmowid.Core.Member, allow_nil?: true
  end

  identities do
    # The index has no organization, so that deleting transfers finds their proposals by it too.
    identity :unique_transaction, [:transaction_id], all_tenants?: true
  end
end
