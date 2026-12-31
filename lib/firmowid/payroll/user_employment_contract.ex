defmodule Firmowid.Payroll.UserEmploymentContract do
  @moduledoc "Ash resource representing a user's employment contract."
  use Gettext, backend: Firmowid.Gettext

  use Ash.Resource,
    simple_notifiers: [Firmowid.Core.Notifiers.InboxChanged],
    otp_app: :firmowid,
    domain: Firmowid.Payroll,
    authorizers: [Ash.Policy.Authorizer],
    data_layer: AshPostgres.DataLayer,
    extensions: [AshStateMachine, AshOban]

  alias AshOban.Checks.AshObanInteraction
  alias Firmowid.Blobs
  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Core.Member
  alias Firmowid.Payroll.Actions.NotifyAdminsAboutSignedContract
  alias Firmowid.Payroll.Actions.RemindEmployee
  alias Firmowid.Payroll.Changes.AddContractByHand
  alias Firmowid.Payroll.Changes.MaybeActivateContract
  alias Firmowid.Payroll.Changes.NotifyEmployeeToSign
  alias Firmowid.Payroll.Changes.RecordContractRate
  alias Firmowid.Payroll.Changes.SyncUserBankAccount
  alias Firmowid.Payroll.Signals
  alias Firmowid.Payroll.UserEmploymentContract.Worker.ActivateSigned
  alias Firmowid.Resource

  require Resource

  @contract_details_fields [
    :starts_at,
    :contract_type,
    :position,
    :status,
    :signed_at,
    :payout_day,
    :payout_month_offset
  ]

  postgres do
    table "user_employment_contracts"
    repo Firmowid.Repo

    references do
      reference :member, on_delete: :delete
    end
  end

  state_machine do
    state_attribute :status
    initial_states [:pending_signature]
    default_initial_state :pending_signature

    transitions do
      transition :submit_signed, from: :pending_signature, to: :signed
      transition :activate, from: :signed, to: :active
    end
  end

  oban do
    use_tenant_from_record? true

    triggers do
      trigger :activate_signed_contracts do
        action :activate
        read_action :read_global
        where expr(status == :signed and starts_at <= today())
        scheduler_cron "0 3 * * *"
        max_attempts 3
        queue :default

        worker_module_name ActivateSigned
        scheduler_module_name Firmowid.Payroll.UserEmploymentContract.Scheduler.ActivateSigned
      end
    end
  end

  code_interface do
    define :read, action: :read
    define :list, action: :list
    define :destroy, action: :destroy
    define :read_global, action: :read_global
    define :notify_admins, args: [:signal]
  end

  actions do
    defaults [:read, :destroy]

    read :list do
      description "Returns all employment contracts given member_id."

      argument :member_id, :uuid

      prepare build(filter: expr(member_id == ^arg(:member_id))) do
        where present(:member_id)
      end
    end

    read :read_global do
      description "Unscoped read for AshOban schedulers — reads across all organizations."
      multitenancy :allow_global
      pagination keyset?: true
    end

    read :load_pending_contract do
      description "Returns pending_signature contract for a member or nil."
      argument :member_id, :uuid, allow_nil?: false
      get? true

      prepare build(filter: expr(member_id == ^arg(:member_id) and status == :pending_signature))
    end

    read :load_current_contract do
      description """
      Returns the contract currently in effect for a member, or nil.
      """

      argument :member_id, :uuid, allow_nil?: false
      get? true

      prepare build(
                filter:
                  expr(
                    member_id == ^arg(:member_id) and
                      status in [:pending_signature, :signed, :active] and
                      starts_at <= today()
                  ),
                sort: [starts_at: :desc],
                limit: 1
              )
    end

    create :create do
      description "Create an employment contract record for a member from an uploaded document."
      primary? true

      accept [:salary, :member_id, :blob_id, :hourly_rate_confirmed | @contract_details_fields]

      argument :bank_account_number, :string

      validate present([:blob_id, :salary])

      change RecordContractRate
      change MaybeActivateContract
      change SyncUserBankAccount
      change NotifyEmployeeToSign
    end

    create :add_by_hand do
      description "An admin records a contract without its document; the employee gets no email."

      accept [:member_id | @contract_details_fields -- [:status]]

      argument :hourly_rate, :decimal, constraints: [min: 0]

      change AddContractByHand
      change MaybeActivateContract
    end

    update :attach_document do
      description """
      Attaches the uploaded document to a contract added by hand with the same start date. The
      contract's status stays, and the employee gets no email.
      """

      accept [:salary, :blob_id, :hourly_rate_confirmed | @contract_details_fields -- [:status]]
      require_atomic? false

      argument :bank_account_number, :string

      validate present([:blob_id, :salary])

      change RecordContractRate
      change SyncUserBankAccount
    end

    update :update do
      description "Update employment contract details."
      primary? true

      accept @contract_details_fields

      require_atomic? false

      # There would be nothing for the employee to download and sign.
      validate present(:blob_id) do
        where [changing(:status), attribute_equals(:status, :pending_signature)]
        message "needs the contract document"
      end

      change MaybeActivateContract
    end

    update :submit_signed do
      description "Employee submits signed contract, replacing the original blob."
      accept []
      require_atomic? false

      argument :upload_path, :string, allow_nil?: false
      argument :upload_filename, :string, allow_nil?: true

      change transition_state(:signed)

      # Replace the blob with the uploaded signed contract
      change fn changeset, context ->
        upload_path = Ash.Changeset.get_argument(changeset, :upload_path)

        upload_filename =
          Ash.Changeset.get_argument(changeset, :upload_filename) || "umowa.pdf"

        case Blobs.create_or_reuse_blob(
               upload_path,
               "application/pdf",
               upload_filename,
               tenant: context.tenant,
               actor: context.actor
             ) do
          {:ok, blob} ->
            Ash.Changeset.force_change_attribute(changeset, :blob_id, blob.id)

          {:error, error} ->
            Ash.Changeset.add_error(changeset, error)
        end
      end

      change MaybeActivateContract

      emit Signals, :employment_contract_signed, fields: [contract_id: :id]
    end

    update :activate do
      description "Activate a signed contract (scheduled job)."
      accept []
      require_atomic? false

      change transition_state(:active)
    end

    action :notify_admins do
      description "Emails organization admins that an employee submitted a signed contract."
      argument :signal, Signals.EmploymentContractSigned, allow_nil?: false
      run NotifyAdminsAboutSignedContract
    end

    action :remind_employee, :atom do
      description "Emails an employee about a contract to sign or a missing bank account number, unless they got it lately."
      constraints one_of: [:sent, :sent_recently]

      argument :about, :atom,
        allow_nil?: false,
        constraints: [one_of: [:contract, :payout_details]]

      argument :record_id, :uuid,
        allow_nil?: false,
        description: "The contract, or the member whose number is missing."

      run RemindEmployee
    end
  end

  policies do
    bypass [{SystemActorRole, roles: [:avatar_cleanup]}, action(:read)] do
      authorize_if expr(blob_id == ^actor(:blob_id))
    end

    bypass [
      {SystemActorRole, roles: [:organization_cleanup]},
      action([:list, :destroy])
    ] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    # The nightly activation has no actor, so the policy of every read below would hide all
    # contracts from it. A bypass, because regular policies must all pass.
    bypass AshObanInteraction do
      authorize_if action([:read_global, :activate])
    end

    policy action([:create, :attach_document]) do
      authorize_if {SystemActorRole, roles: [:document_blob_processor]}
      forbid_if always()
    end

    policy action(:add_by_hand) do
      authorize_if {ActorRole, role: :admin}
    end

    policy action_type(:read) do
      authorize_if {ActorRole, role: :admin}
      authorize_if expr(member_id == ^actor([:member, :id]))

      authorize_if {SystemActorRole, roles: [:document_blob_processor, :employment_contract_notifier]}
    end

    policy action(:update) do
      authorize_if {ActorRole, role: :admin}
    end

    policy action(:remind_employee) do
      authorize_if {ActorRole, role: :admin}
    end

    policy action(:submit_signed) do
      authorize_if expr(member_id == ^actor([:member, :id]) and status == :pending_signature)
    end

    policy action(:activate) do
      authorize_if {SystemActorRole, roles: [:document_blob_processor]}
      authorize_if expr(member_id == ^actor([:member, :id]))
      authorize_if {ActorRole, role: :admin}
      forbid_if always()
    end

    # Strict: a job that loses the bypass above fails instead of finding no contracts.
    policy action(:read_global) do
      access_type :strict
      forbid_if always()
    end

    policy action(:notify_admins) do
      authorize_if signal_in(Signals, :employment_contract_signed)
    end
  end

  validations do
    validate Firmowid.Core.Validations.MemberInOrganization,
      on: [:create],
      where: [present(:member_id)]
  end

  multitenancy do
    strategy :attribute
    attribute :organization_id
  end

  attributes do
    uuid_v7_primary_key :id

    # Unknown for a contract added by hand without a rate.
    attribute :salary, AshMoney.Types.Money, allow_nil?: true
    attribute :starts_at, :date, allow_nil?: false
    attribute :signed_at, :date, allow_nil?: true
    attribute :hourly_rate_confirmed, :boolean
    attribute :payout_day, :integer, constraints: [min: 1, max: 31]
    attribute :payout_month_offset, :integer, constraints: [min: 0, max: 1]

    attribute :contract_type, :atom,
      constraints: [one_of: [:uop, :b2b, :uz, :uod]],
      allow_nil?: true

    attribute :position, :string, allow_nil?: true

    attribute :status, :atom,
      constraints: [one_of: [:pending_signature, :signed, :active]],
      default: :pending_signature,
      allow_nil?: false

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :member, Member do
      allow_nil? false
      attribute_writable? true
    end

    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :blob, Firmowid.Blobs.Blob do
      description "The contract document; a contract added by hand has none."
      allow_nil? true
      attribute_writable? true
    end

    has_one :user_salary, Firmowid.Payroll.UserSalary do
      destination_attribute :employment_contract_id
    end
  end

  signals_in do
    from Signals do
      on :employment_contract_signed, :notify_admins, delivery: {AshOban.Signals, queue: :default, max_attempts: 3}
    end
  end

  identities do
    identity :unique_contract_per_member_org, [:member_id, :organization_id, :starts_at] do
      # Under the date in the forms; the member has no field there.
      field_names [:starts_at]
      message gettext_noop("A contract with this start date already exists.")
    end

    identity :unique_blob, [:blob_id] do
      message "Blob is already associated with another employment contract"
    end
  end
end
