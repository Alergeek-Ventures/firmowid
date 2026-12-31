defmodule Firmowid.Payroll.UserSalary do
  @moduledoc """
  A member's hourly rate from `starts_at` until the start of their next salary.

  `bulk_create_salaries` sets new rates for several members in one transaction.
  """
  use Ash.Resource,
    domain: Firmowid.Payroll,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    simple_notifiers: [Firmowid.Core.Notifiers.InboxChanged]

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.SystemActorRole
  alias Firmowid.Resource

  require Resource

  postgres do
    table "user_salaries"
    repo Firmowid.Repo

    references do
      reference :member, on_delete: :delete
    end
  end

  code_interface do
    define :read, action: :read
    define :list, action: :list
    define :destroy, action: :destroy
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      description "Create a salary record for an organization member."
      primary? true
      accept [:hourly_rate, :member_id, :starts_at]

      argument :bank_account_number, :string do
        description "When given, replaces the member's bank account number in the same transaction; empty clears it."
      end

      change {Firmowid.Payroll.Changes.SkipUnchangedRate, []}
      change Firmowid.Payroll.Changes.UpdateMemberBankAccount
    end

    read :list do
      description """
      Returns all salaries for all members.
      Can be filtered by active_at (date) to return salaries active on a specific date and by member_id to return one member's salaries.
      """

      argument :user_id, :uuid, description: "Only the salaries of this account's memberships."
      argument :member_id, :uuid, description: "Only this member's salaries."
      argument :active_at, :date

      prepare build(sort: [starts_at: :desc])

      prepare build(filter: expr(member.user_id == ^arg(:user_id))) do
        where present(:user_id)
      end

      prepare build(filter: expr(member_id == ^arg(:member_id))) do
        where present(:member_id)
      end

      prepare build(
                filter:
                  expr(
                    type(starts_at, :date) <= ^arg(:active_at) and
                      (is_nil(ends_at) or
                         type(ends_at, :date) > ^arg(:active_at))
                  )
              ) do
        where present(:active_at)
      end
    end

    create :record_contract_rate do
      description "Record the hourly rate of a contract, replacing a rate that starts at the same moment."
      accept [:hourly_rate, :member_id, :starts_at, :employment_contract_id]

      upsert? true
      upsert_identity :unique_starts_at_per_member
      upsert_fields [:hourly_rate, :employment_contract_id]
    end

    action :bulk_create_salaries, {:array, :struct} do
      description """
      Admin-only. Creates new salaries for multiple employees in a single atomic transaction.
      Uses Ash.bulk_create for proper transaction management.
      """

      argument :entries, {:array, :map}, allow_nil?: false

      run fn input, context ->
        result =
          Firmowid.Payroll.create_salary(
            input.arguments.entries,
            actor: context.actor,
            tenant: context.tenant,
            bulk_options: [
              transaction: :all,
              return_records?: true,
              return_errors?: true,
              stop_on_error?: true
            ]
          )

        case result do
          %Ash.BulkResult{status: :success} ->
            {:ok, result.records}

          %Ash.BulkResult{errors: errors} ->
            {:error, List.first(errors)}
        end
      end
    end
  end

  policies do
    bypass [
      {SystemActorRole, roles: [:organization_cleanup]},
      action([:read, :list, :destroy])
    ] do
      authorize_if expr(not is_nil(^actor(:org_id)) and organization_id == ^actor(:org_id))
    end

    bypass {ActorRole, role: :admin} do
      authorize_if always()
    end

    bypass action_type(:read) do
      authorize_if {SystemActorRole, roles: [:document_blob_processor]}
    end

    policy action_type(:create) do
      authorize_if {SystemActorRole, roles: [:document_blob_processor]}
      forbid_if always()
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

    attribute :hourly_rate, :decimal do
      public? true
      allow_nil? false
      constraints min: 0
    end

    attribute :starts_at, :utc_datetime do
      public? true
      allow_nil? false
      default &DateTime.utc_now/0
    end

    Resource.firmowid_timestamps()
  end

  relationships do
    belongs_to :member, Firmowid.Core.Member do
      allow_nil? false
      attribute_writable? true
    end

    belongs_to :organization, Firmowid.Core.Organization do
      allow_nil? false
    end

    belongs_to :employment_contract, Firmowid.Payroll.UserEmploymentContract do
      # A rate set by hand has no contract.
      allow_nil? true
      attribute_writable? true
    end
  end

  calculations do
    calculate :ends_at,
              :date,
              expr(
                first(Firmowid.Payroll.UserSalary,
                  field: :starts_at,
                  query: [
                    filter: expr(member_id == parent(member_id) and starts_at > parent(starts_at)),
                    sort: [starts_at: :asc]
                  ]
                )
              ) do
      description "The start of the member's next salary, which ends this one."
    end

    calculate :monthly_payout, :map, Firmowid.Payroll.UserSalary.Calculations.MonthlyPayout do
      description """
      Calculates one month's net pay from its declarations and sourced payroll
      facts, without inventing missing history.
      """

      argument :month, :date, allow_nil?: false
    end

    calculate :payout_estimates,
              {:array, Firmowid.Payroll.UserSalary.Types.PayoutEstimate},
              Firmowid.Payroll.UserSalary.Calculations.PayoutEstimates do
      description "A complete current tax profile selects one estimate. Otherwise returns hypothetical variants. No annual limits, progressive PIT or PPK are tracked."
      argument :month, :date, allow_nil?: false
    end

    calculate :monthly_amount,
              AshMoney.Types.Money,
              Firmowid.Payroll.UserSalary.Calculations.MonthlyAmount do
      description "Expected salary using this rate and the employee's rounded-up session hours for a month."
      argument :month, :date, allow_nil?: false
    end
  end

  identities do
    identity :unique_starts_at_per_member, [:member_id, :organization_id, :starts_at] do
      nils_distinct? false
      message "Member already has salary record with the same start date"
    end
  end
end
