# `:create` runs only through the conversation's relationship; `:read_global` and `:destroy` only from the AshOban trigger.
# credo:disable-for-this-file AshCredo.Check.Design.MissingCodeInterface
defmodule Firmowid.Assistant.Attachment do
  @moduledoc """
  A cost invoice file the user attached to an assistant message. It only waits here: it becomes a
  cost invoice, and is read, when the user approves the assistant's plan to add it. The model gets
  the file's id and name, never its content.

  The bytes stay in the database, unlike files in `Firmowid.Blobs`: they are written with the
  message, go with the conversation, and are deleted after a week.
  """
  use Ash.Resource,
    domain: Firmowid.Assistant,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban]

  alias AshOban.Checks.AshObanInteraction
  alias Firmowid.Assistant.Conversation
  alias Firmowid.Checks.AtLeastRole

  postgres do
    table "assistant_attachments"
    repo Firmowid.Repo

    references do
      reference :conversation, on_delete: :delete
      reference :organization, on_delete: :delete
    end

    custom_indexes do
      index [:conversation_id]
    end
  end

  oban do
    use_tenant_from_record? true

    triggers do
      trigger :delete_expired do
        action :destroy
        read_action :read_global
        where expr(inserted_at < ago(7, :day))
        scheduler_cron "0 * * * *"
        queue :default
        worker_module_name Firmowid.Assistant.Attachment.Worker.DeleteExpired
        scheduler_module_name Firmowid.Assistant.Attachment.Scheduler.DeleteExpired
      end
    end
  end

  actions do
    defaults [:read, :destroy]

    read :read_global do
      description "Reads across all organizations, for the cleanup of expired files."
      multitenancy :allow_global
      pagination keyset?: true
    end

    create :create do
      description "Keeps a file with the message being sent."
      primary? true
      accept [:id, :file_name, :content_type, :data]
    end

    action :add_cost_invoice, :map do
      description "Add a cost invoice from a file the user attached in the assistant's conversation."

      constraints fields: [
                    status: [
                      type: :atom,
                      allow_nil?: false,
                      constraints: [one_of: [:reading, :already_added]],
                      description:
                        "reading: the file is read in the background, usually within a minute; pass file_id to " <>
                          "wait_for_cost_invoice_files. already_added: the file is already a cost invoice, cost_invoice_id, " <>
                          "linked to the bank transactions in transaction_ids."
                    ],
                    file_id: [type: :uuid, allow_nil?: true],
                    cost_invoice_id: [type: :uuid, allow_nil?: true],
                    transaction_ids: [type: {:array, :uuid}, allow_nil?: false]
                  ]

      argument :attachment_id, :uuid,
        allow_nil?: false,
        description: "The attached file's id, from the user's message."

      argument :transaction_id, :uuid, description: "The bank transaction this invoice pays, when the user names one."

      argument :replaces_file_id, :uuid,
        description:
          "When this file stands in for one from list_unread_cost_invoice_files, that one's id; it is then deleted."

      run Firmowid.Assistant.Actions.AddCostInvoice
    end
  end

  policies do
    bypass AshObanInteraction do
      authorize_if action([:read_global, :destroy])
    end

    policy action_type(:create) do
      description "Only an authorized session action may attach a file through its relationship."
      authorize_if accessing_from(Conversation, :attachments)
    end

    policy action(:read) do
      authorize_if relates_to_actor_via([:conversation, :user])
    end

    # The roles that add cost invoices.
    policy action([:create, :read, :add_cost_invoice]) do
      authorize_if {AtLeastRole, role: :accountant}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  # A file never changes, so only its creation time is meaningful.
  # credo:disable-for-next-line AshCredo.Check.Design.MissingTimestamps
  attributes do
    # The message names the file by this id, so it is chosen before both are saved.
    uuid_v7_primary_key :id, writable?: true
    attribute :file_name, :string, allow_nil?: false
    attribute :content_type, :string, allow_nil?: false, constraints: [allow_empty?: true]
    attribute :data, :binary, allow_nil?: false, sensitive?: true, select_by_default?: false
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :conversation, Conversation, allow_nil?: false
    belongs_to :organization, Firmowid.Core.Organization, allow_nil?: false
  end
end
