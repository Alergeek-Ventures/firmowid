# credo:disable-for-this-file AshCredo.Check.Refactor.LargeResource
defmodule Firmowid.Assistant.Conversation do
  @moduledoc "Assistant sessions, context and lifecycle owned by a user within an organization."
  use Ash.Resource,
    domain: Firmowid.Assistant,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban, AshStateMachine],
    notifiers: [Ash.Notifier.PubSub]

  alias AshOban.Checks.AshObanInteraction
  alias Firmowid.Assistant
  alias Firmowid.Assistant.Changes.AllowNotes
  alias Firmowid.Assistant.Changes.AppendMessage
  alias Firmowid.Assistant.Changes.EnforceQuestionLimit
  alias Firmowid.Assistant.Changes.MarkImpersonation
  alias Firmowid.Assistant.Changes.RecordApproval
  alias Firmowid.Assistant.Changes.ReplaceNotes
  alias Firmowid.Assistant.Changes.SetAnalysisSubject
  alias Firmowid.Assistant.Changes.SetSubject
  alias Firmowid.Assistant.Transcript
  alias Firmowid.Checks.AtLeastRole
  alias Firmowid.Checks.PlanIncludes

  postgres do
    table "assistant_conversations"
    repo Firmowid.Repo

    references do
      reference :user, on_delete: :delete
      reference :organization, on_delete: :delete
    end

    custom_indexes do
      index [:organization_id, :user_id, :inserted_at, :id]
    end
  end

  oban do
    use_tenant_from_record? true

    triggers do
      trigger :respond do
        action :respond
        scheduler_cron false
        queue :assistant
        actor_persister :none
        default_actor %{assistant_worker?: true}

        read_metadata fn record ->
          %{
            run_id: record.run_id,
            impersonated?: Ash.Resource.get_metadata(record, :impersonated?) || false
          }
        end

        where expr(status == :running)
        worker_read_action :read_for_job
        on_error :fail
        on_error_fails_job? true
        max_attempts 1
        timeout to_timeout(minute: 10)
        lock_for_update? false
        worker_module_name Firmowid.Assistant.Conversation.Worker.Respond
        scheduler_module_name Firmowid.Assistant.Conversation.Scheduler.Respond
      end

      trigger :take_notes do
        action :take_notes
        read_action :read_global
        scheduler_cron "*/5 * * * *"
        queue :assistant_notes
        actor_persister :none
        default_actor %{assistant_worker?: true}

        # The conversation went quiet and the user wrote something since its last notes. One
        # waiting for a decision is not over: the plan may be to forget what it said.
        where expr(
                status in [:idle, :failed] and updated_at < ago(10, :minute) and
                  exists(messages, role == :user and inserted_at > parent(noted_until))
              )

        max_attempts 3
        on_error :skip_notes
        on_error_fails_job? true
        timeout to_timeout(minute: 3)
        lock_for_update? false
        worker_module_name Firmowid.Assistant.Conversation.Worker.TakeNotes
        scheduler_module_name Firmowid.Assistant.Conversation.Scheduler.TakeNotes
      end
    end
  end

  state_machine do
    state_attribute :status
    initial_states [:idle, :running]
    default_initial_state :idle

    transitions do
      transition :send_message, from: [:idle, :failed], to: :running
      transition :respond_to_plan, from: :awaiting_approval, to: :running
      transition :append_response, from: :running, to: :running
      transition :await_approval, from: :running, to: :awaiting_approval
      transition :complete, from: :running, to: :idle
      transition :fail, from: :running, to: :failed
    end
  end

  code_interface do
    define :respond
    define :append_response
    define :await_approval
    define :complete
    define :fail
    define :read_for_job, get_by: [:id]
    define :read_global
    define :take_notes
    define :save_notes
    define :skip_notes
  end

  actions do
    defaults [:read]

    read :list do
      description "Lists the actor's conversations, newest first."
      prepare build(sort: [inserted_at: :desc, id: :desc])

      pagination do
        required? false
        keyset? true
        default_limit 20
        max_page_size 100
      end
    end

    read :read_for_job do
      description "Reads only the running conversation belonging to this job's run."

      filter expr(
               status == :running and
                 run_id == ^context([:ash_oban, :job, :args, "metadata", "run_id"])
             )
    end

    read :read_global do
      description "Reads across organizations, for the scheduler of the notes."
      multitenancy :allow_global
      pagination keyset?: true
    end

    create :start do
      description "Starts an independent conversation and enqueues its first response."
      primary? true
      accept []
      argument :text, :string, constraints: [max_length: 20_000]

      argument :attachments, {:array, :map},
        default: [],
        constraints: [max_length: 10],
        sensitive?: true

      change relate_actor(:user)
      change transition_state(:running)
      change EnforceQuestionLimit
      change AppendMessage, only_when_valid?: true
      change set_attribute(:run_id, &Ash.UUID.generate/0)
      change MarkImpersonation
      change AllowNotes
      change run_oban_trigger(:respond)
    end

    create :for_subject do
      description "Starts an idle conversation with an authorized subject, awaiting the user's question."
      accept []

      argument :subject_type, :atom,
        allow_nil?: false,
        constraints: [one_of: [:transaction, :sales_invoice, :cost_invoice, :employee, :project]]

      argument :subject_id, :uuid, allow_nil?: false
      change relate_actor(:user)
      change SetSubject, only_when_valid?: true
      change AllowNotes
    end

    create :for_analysis do
      description "Starts an idle conversation about an analysis view, awaiting the user's question."
      accept []

      argument :view, :atom,
        allow_nil?: false,
        constraints: [one_of: [:summary, :trends, :projects]]

      argument :from, :date, allow_nil?: false
      argument :to, :date, allow_nil?: false
      argument :month, :date

      argument :tag_filters, {:array, :term},
        default: [],
        description:
          "the analysis filters on screen, as `YearSummary.get/3` takes them: `{:company}`, `{:taxes}` or `{:project, id}`"

      argument :title, :string, allow_nil?: false, constraints: [max_length: 200]
      change relate_actor(:user)
      change SetAnalysisSubject, only_when_valid?: true
      change AllowNotes
    end

    update :send_message do
      description "Appends a user turn and enqueues its durable response at the rendered revision."
      primary? true
      accept []
      require_atomic? false
      argument :text, :string, constraints: [max_length: 20_000]

      argument :attachments, {:array, :map},
        default: [],
        constraints: [max_length: 10],
        sensitive?: true

      argument :expected_version, :integer, allow_nil?: false
      validate compare(:expected_version, is_equal: :version), message: "stale_conversation"
      change transition_state(:running)
      change EnforceQuestionLimit
      change AppendMessage, only_when_valid?: true
      change set_attribute(:approvals, %{})
      change set_attribute(:error, nil)
      change set_attribute(:run_id, &Ash.UUID.generate/0)
      change MarkImpersonation
      change AllowNotes
      change run_oban_trigger(:respond)
    end

    update :respond_to_plan do
      description "Approves or denies exactly the pending calls at the rendered revision."
      accept []
      require_atomic? false
      argument :decision, :atom, allow_nil?: false, constraints: [one_of: [:approve, :deny]]
      argument :expected_version, :integer, allow_nil?: false

      argument :refusals, :map,
        default: %{},
        description: "Why the card did not let the user approve a call, by the call's id."

      validate compare(:expected_version, is_equal: :version), message: "stale_conversation"
      change transition_state(:running)
      change RecordApproval, only_when_valid?: true
      change set_attribute(:error, nil)
      change set_attribute(:run_id, &Ash.UUID.generate/0)
      change MarkImpersonation
      change AllowNotes
      change run_oban_trigger(:respond)
    end

    update :respond do
      description "Executes one assistant run without replaying financial operations."
      transaction? false
      require_atomic? false
      accept []
      manual Firmowid.Assistant.Actions.Respond
    end

    update :append_response do
      description "Stores one completed assistant or tool message in the running session."
      accept []
      require_atomic? false
      argument :role, :atom, allow_nil?: false, constraints: [one_of: [:assistant, :tool]]
      argument :parts, {:array, :map}, allow_nil?: false, constraints: [min_length: 1]
      change transition_state(:running)

      change fn changeset, _context ->
               Ash.Changeset.manage_relationship(
                 changeset,
                 :messages,
                 %{
                   role: Ash.Changeset.get_argument(changeset, :role),
                   parts: Ash.Changeset.get_argument(changeset, :parts)
                 },
                 type: :create
               )
             end,
             only_when_valid?: true
    end

    update :await_approval do
      description "Pauses the running turn for a version-bound user decision."
      accept []
      require_atomic? false
      change transition_state(:awaiting_approval)
      change set_attribute(:approvals, %{})
    end

    update :complete do
      description "Completes the running turn."
      accept []
      require_atomic? false
      change transition_state(:idle)
      change set_attribute(:approvals, %{})
    end

    update :fail do
      description "Closes unanswered calls as unknown without replaying financial operations."
      accept []
      require_atomic? false
      argument :reason, :string, allow_nil?: false, default: "response_failed"
      change transition_state(:failed)
      change set_attribute(:error, arg(:reason))
      change set_attribute(:approvals, %{})

      change fn changeset, context ->
               messages =
                 Assistant.list_messages!(%{conversation_id: changeset.data.id},
                   actor: context.actor,
                   tenant: context.tenant,
                   context: context.source_context,
                   page: false
                 )

               Ash.Changeset.manage_relationship(
                 changeset,
                 :messages,
                 Transcript.unknown_results(messages),
                 type: :create
               )
             end,
             only_when_valid?: true
    end

    update :take_notes do
      description "Writes notes of what the conversation said since its last ones."
      transaction? false
      require_atomic? false
      accept []
      manual Firmowid.Assistant.Actions.TakeNotes
    end

    update :save_notes do
      description "Saves the notes of the messages up to `noted_until`."
      accept []
      require_atomic? false
      argument :notes, {:array, :map}, allow_nil?: false
      argument :outdated_ids, {:array, :uuid}, allow_nil?: false
      argument :noted_until, :utc_datetime_usec, allow_nil?: false
      # Stale once the user had it forgotten or a superuser joined (see `noted_until`).
      change filter(expr(noted_until < ^arg(:noted_until)))
      change set_attribute(:noted_until, arg(:noted_until))
      change atomic_update(:updated_at, expr(updated_at))
      change ReplaceNotes
    end

    update :skip_notes do
      description "Keeps what the conversation said until now out of the notes."
      accept []
      change atomic_update(:noted_until, expr(if is_nil(noted_until), do: nil, else: now()))
      change atomic_update(:updated_at, expr(updated_at))
    end
  end

  policies do
    # Starting or continuing a conversation belongs to the plans with the assistant, within
    # their monthly questions (`EnforceQuestionLimit`); reading earlier ones and the jobs
    # finishing a started turn stay open.
    policy action([:start, :for_subject, :for_analysis, :send_message, :respond_to_plan]) do
      forbid_unless {PlanIncludes, feature: :assistant}
      authorize_if always()
    end

    # Only the assistant's storage/lifecycle actions accept AshOban's context.
    # This context is deliberately NOT passed to any financial tool.
    policy action([
             :read_for_job,
             :read_global,
             :respond,
             :append_response,
             :await_approval,
             :complete,
             :fail,
             :take_notes,
             :save_notes
           ]) do
      authorize_if AshObanInteraction
    end

    policy action([:start, :for_subject, :for_analysis]) do
      authorize_if relating_to_actor(:user)
    end

    # The analysis figures come from the year summaries, which members from invoicing up read.
    policy action(:for_analysis) do
      authorize_if {AtLeastRole, role: :invoicing}
    end

    policy action([:read, :list, :send_message, :respond_to_plan]) do
      authorize_if relates_to_actor_via(:user)
    end

    # The user forgets through `Firmowid.Assistant.Note`; a failed job passes over what it could
    # not note.
    policy action(:skip_notes) do
      authorize_if AshObanInteraction
      authorize_if relates_to_actor_via(:user)
    end

    policy action([
             :start,
             :for_subject,
             :read,
             :list,
             :send_message,
             :respond_to_plan
           ]) do
      authorize_if {AtLeastRole, role: :employee}
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Firmowid.PubSub
    prefix "assistant:conversation"
    transform fn notification -> {:assistant_updated, notification.data.id} end
    publish_all :create, [:id]
    publish_all :update, [:id], except: [:respond, :take_notes, :save_notes, :skip_notes]
  end

  changes do
    # Every write of the conversation is bound to the version it was made from. The manual
    # run writes through these actions instead. Notes leave the conversation as the user sees it.
    change optimistic_lock(:version),
      on: [:update],
      where: [negate(action_is([:respond, :take_notes, :save_notes, :skip_notes]))]
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :subject, :map
    attribute :title, :string

    attribute :status, :atom,
      allow_nil?: false,
      default: :idle,
      constraints: [one_of: [:idle, :running, :awaiting_approval, :failed]]

    attribute :version, :integer, allow_nil?: false, default: 1
    attribute :error, :string
    attribute :run_id, :uuid
    attribute :approvals, :map, allow_nil?: false, default: %{}

    attribute :noted_until, :utc_datetime_usec do
      description """
      Messages up to this moment are in the notes already or must not get there. Nil when the
      assistant may not remember this conversation (see `Changes.AllowNotes`).
      """
    end

    timestamps()
  end

  relationships do
    belongs_to :user, Firmowid.Core.User, allow_nil?: false
    belongs_to :organization, Firmowid.Core.Organization, allow_nil?: false
    has_many :messages, Firmowid.Assistant.Message, sort: [id: :asc]
    has_many :attachments, Firmowid.Assistant.Attachment
    has_many :notes, Firmowid.Assistant.Note
  end
end
