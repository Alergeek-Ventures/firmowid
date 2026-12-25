# Every update is a lifecycle step with side effects, so none is a safe primary.
# credo:disable-for-this-file AshCredo.Check.Design.MissingPrimaryAction
defmodule Firmowid.Finances.Requisition do
  @moduledoc """
  GoCardless bank connection requisition.

  Tracks the lifecycle of a bank connection request.
  """
  use Ash.Resource,
    simple_notifiers: [
      Firmowid.Core.Notifiers.InboxChanged,
      Firmowid.Finances.Notifiers.OnboardingStepCompleted
    ],
    domain: Firmowid.Finances,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshStateMachine, AshOban],
    notifiers: [Ash.Notifier.PubSub]

  alias AshOban.Checks.AshObanInteraction
  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Finances.Changes.DeleteRemoteRequisition
  alias Firmowid.Resource

  require Resource

  postgres do
    table "requisitions"
    repo Firmowid.Repo
  end

  state_machine do
    state_attribute :status
    initial_states [:pending]
    default_initial_state :pending

    transitions do
      transition :accept, from: :pending, to: :accepted
      transition :reject, from: [:pending, :accepted], to: :rejected
      transition :cancel, from: :pending, to: :rejected
      transition :auto_reject, from: :pending, to: :rejected
      transition :expire, from: :accepted, to: :expired
    end
  end

  oban do
    use_tenant_from_record? true

    triggers do
      # GoCardless has no callback, but it sends the owner back once the bank
      # answered, so :check_now starts the check instead of a scheduler.
      # A requisition whose owner never comes back is left to :auto_reject.
      trigger :check_status do
        action :check_status
        read_action :read_global
        where expr(status == :pending)
        scheduler_cron false
        max_attempts 7
        queue :requisition_checks

        worker_module_name Firmowid.Finances.Requisition.Worker.CheckStatus
      end

      trigger :auto_reject do
        action :auto_reject
        read_action :read_global
        where expr(status == :pending and inserted_at < ago(1, "hour"))
        scheduler_cron "0 * * * *"
        max_attempts 3
        queue :requisition_checks

        worker_module_name Firmowid.Finances.Requisition.Worker.AutoReject
        scheduler_module_name Firmowid.Finances.Requisition.Scheduler.AutoReject
      end

      # :destroy locks the row and compares it with the worker's read before it calls the bank.
      # credo:disable-for-next-line Checks.RepeatTriggerFilter
      trigger :cleanup_orphan do
        action :destroy
        read_action :read_global
        where expr(inserted_at < ago(1, "hour") and not exists(bank_accounts, true))
        scheduler_cron "0 * * * *"
        max_attempts 3
        queue :requisition_checks

        worker_module_name Firmowid.Finances.Requisition.Worker.CleanupOrphan
        scheduler_module_name Firmowid.Finances.Requisition.Scheduler.CleanupOrphan
      end

      # :accept starts it right away; the schedule repeats it for the requisitions still
      # without the date, such as those accepted before it was stored.
      trigger :fetch_access_expiry do
        action :fetch_access_expiry
        read_action :read_global
        where expr(status == :accepted and is_nil(access_expires_at))
        # Daily, because GoCardless may never report the date of some of them.
        scheduler_cron "30 4 * * *"
        max_attempts 3
        queue :requisition_checks

        worker_module_name Firmowid.Finances.Requisition.Worker.FetchAccessExpiry
        scheduler_module_name Firmowid.Finances.Requisition.Scheduler.FetchAccessExpiry
      end

      trigger :delete_remote do
        action :delete_remote
        read_action :read_global
        where expr(status in [:rejected, :expired] and is_nil(remote_deleted_at))
        scheduler_cron "0 * * * *"
        max_attempts 5
        queue :requisition_checks

        worker_module_name Firmowid.Finances.Requisition.Worker.DeleteRemote
        scheduler_module_name Firmowid.Finances.Requisition.Scheduler.DeleteRemote
      end
    end
  end

  code_interface do
    define :list, action: :list
    define :destroy, action: :destroy
    define :read_global, action: :read_global
    define :persist, action: :persist
    define :adopt_from_onboarding, action: :adopt_from_onboarding
    define :check_status, action: :check_status
    define :fetch_access_expiry, action: :fetch_access_expiry
    define :auto_reject, action: :auto_reject
    define :delete_remote, action: :delete_remote
    define :accept
    define :reject
    define :expire
  end

  actions do
    defaults [:read]

    read :list do
      description "List requisitions, optionally filtered by status and remote deletion state."

      argument :remote_deleted?, :boolean do
        description "Omit to list all requisitions; false selects pending remote deletion, true selects completed deletion."
      end

      prepare build(filter: expr(is_nil(remote_deleted_at))) do
        where argument_equals(:remote_deleted?, false)
      end

      prepare build(filter: expr(not is_nil(remote_deleted_at))) do
        where argument_equals(:remote_deleted?, true)
      end

      argument :status, :atom do
        description "Omit to list requisitions in every status."
        constraints one_of: [:pending, :accepted, :rejected, :expired]
      end

      prepare build(filter: expr(status == ^arg(:status))) do
        where present(:status)
      end
    end

    read :read_global do
      description "Unscoped read for AshOban schedulers — reads across all organizations."
      multitenancy :allow_global
      pagination keyset?: true
    end

    action :create_requisition, :string do
      description "Create a GoCardless requisition and return its redirect URL."
      argument :institution_id, :string, allow_nil?: false
      argument :max_transaction_days, :integer, allow_nil?: false
      argument :redirect_url, :string, allow_nil?: false

      run Firmowid.Finances.Actions.CreateRequisition
    end

    # Run only by the :create_requisition action with the id GoCardless returned.
    create :persist do
      description "Persist a requisition record created by the external requisition flow."
      accept [:id]
    end

    create :adopt_from_onboarding do
      description """
      Persist the requisition a visitor of the sign-up flow was sent to the bank with, once the
      organization founded from their draft exists, and check its status like a freshly created one.
      """

      accept [:id]

      change after_action(fn _changeset, requisition, _context ->
               AshOban.run_trigger(requisition, :check_status, tenant: requisition.organization_id)

               {:ok, requisition}
             end)
    end

    update :check_now do
      description "Check a pending requisition's status with GoCardless right away."
      require_atomic? false

      change filter(expr(status == :pending))
      change run_oban_trigger(:check_status)
    end

    update :cancel do
      description """
      Reject a pending requisition the bank did not authorize. GoCardless keeps
      such a requisition in a processing status for good, so checking it cannot help.
      """

      require_atomic? false

      argument :error, :string do
        allow_nil? false

        description "The error code GoCardless sent the owner back with, e.g. UserCancelledSession."
      end

      argument :details, :string do
        description "The description GoCardless sent with the error code."
      end

      change filter(expr(status == :pending))
      change transition_state(:rejected)
      change Firmowid.Finances.Changes.ReportFailedConnection
    end

    update :check_status do
      require_atomic? false
      description "AshOban trigger action — polls GoCardless API and transitions state."
      change Firmowid.Finances.Changes.CheckRequisitionStatus
    end

    update :accept do
      description "Accept a requisition and create the linked bank accounts."
      require_atomic? false
      change transition_state(:accepted)
      change Firmowid.Finances.Changes.CreateBankAccounts
      change run_oban_trigger(:fetch_access_expiry)
    end

    update :fetch_access_expiry do
      description "Store when the bank access granted with the requisition ends, as GoCardless reports it."
      require_atomic? false
      change Firmowid.Finances.Changes.FetchAccessExpiry
    end

    update :reject do
      description "Reject a requisition that cannot proceed."
      require_atomic? false
      change transition_state(:rejected)
    end

    update :auto_reject do
      require_atomic? false
      description "Scheduled trigger — rejects requisitions pending for >1 hour."
      # The worker read the record earlier; the bank's acceptance can land in between.
      change filter(expr(status == :pending))
      change transition_state(:rejected)
    end

    destroy :destroy do
      require_atomic? false
      primary? true
      description "Delete a requisition and its remote GoCardless connection."

      # The last change deletes the connection at the bank, which no filter on the DELETE could
      # undo. The lock waits for a running status check, which may have accepted the requisition
      # and linked its accounts since the caller read it.
      change get_and_lock_for_update()
      change Firmowid.Finances.Changes.RefuseChangedStatus
      change DeleteRemoteRequisition
    end

    update :expire do
      require_atomic? false
      description "Expires a requisition when GoCardless reports it as invalid during sync."
      change transition_state(:expired)
    end

    update :delete_remote do
      require_atomic? false
      description "Deletes remote requisition + agreement from GoCardless."
      change DeleteRemoteRequisition
    end
  end

  policies do
    bypass [
      {SystemActorRole, roles: [:organization_cleanup]},
      action([:read, :list])
    ] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    bypass AshObanInteraction do
      authorize_if always()
    end

    # onboarding: the requisition of a visitor's draft moves into the company founded from it
    bypass [
      {SystemActorRole, roles: [:onboarding_connection]},
      action(:adopt_from_onboarding)
    ] do
      authorize_if always()
    end

    # bank_sync: storing the requisition GoCardless created, status transitions
    # delegated from :check_status and expiry detected during transaction sync.
    bypass {SystemActorRole, roles: [:bank_sync]} do
      authorize_if action([:read, :list])
      authorize_if action([:persist, :accept, :reject, :expire])
    end

    policy action(:read_global) do
      forbid_if always()
    end

    # System actors don't manage bank connections
    policy Firmowid.Checks.IsSystemActor do
      forbid_if always()
    end

    policy action([:create_requisition, :check_now, :cancel]) do
      authorize_if {ActorRole, role: :admin}
    end

    # Internal lifecycle actions run through the AshOban interaction bypass.
    policy action([:check_status, :accept, :reject, :fetch_access_expiry]) do
      forbid_if always()
    end

    # :invoicing and :accountant: read-only
    policy [action([:read, :list]), {Firmowid.Checks.AtLeastRole, role: :invoicing}] do
      authorize_if always()
    end

    # Internal actions — should never be called directly
    policy action([:persist, :auto_reject, :destroy, :delete_remote]) do
      forbid_if always()
    end

    policy action(:expire) do
      forbid_if always()
    end
  end

  pub_sub do
    module FirmowidWeb.Core.Endpoint
    prefix "requisition"

    publish :accept, ["linked", :_tenant]
    publish :reject, ["rejected", :_tenant]
    publish :expire, ["expired", :_tenant]
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    # GoCardless assigns the UUID directly — not a UUIDv7.
    attribute :id, :uuid, primary_key?: true, writable?: true, public?: true, allow_nil?: false

    attribute :status, :atom,
      constraints: [one_of: [:pending, :accepted, :rejected, :expired]],
      default: :pending,
      allow_nil?: false,
      public?: true

    attribute :remote_deleted_at, :utc_datetime, public?: true

    attribute :access_expires_at, :utc_datetime do
      public? true

      description "When the owner's consent to read the bank ends and the bank has to be connected again. Empty when GoCardless does not report it."
    end

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    has_many :bank_accounts, Firmowid.Finances.BankAccount do
      destination_attribute :requisition_id
    end
  end

  identities do
    identity :unique_id, [:id]
  end
end
