defmodule Firmowid.Delegations do
  @moduledoc """
  Ash domain for employee business-trip delegations and their settlement.

  All reads and writes use Ash actions with policy-based authorization and
  attribute multitenancy via `organization_id`.
  """

  use Ash.Domain,
    extensions: [Ash.Policy.Authorizer, AshAi]

  alias Firmowid.Checks.ActorRole
  alias Firmowid.Checks.PlanIncludes
  alias Firmowid.Delegations.Delegation
  alias Firmowid.Delegations.DelegationExpense
  alias Firmowid.Delegations.DelegationExpenseRelatedBlob
  alias Firmowid.Delegations.DelegationReferenceCounter

  resources do
    resource Delegation do
      define :create_delegation, action: :create
      define :get_delegation, action: :read, get_by: [:id]
      define :get_delegation_by_reference, action: :by_reference, args: [:reference]
      define :list_delegations, action: :list
      define :list_delegations_for_member, action: :list, args: [:member_id]
      define :update_pending_delegation, action: :update_pending, get_by: [:id]
      define :prepare_delegation_command, action: :prepare_command, get_by: [:id]
      define :update_delegation_billing_month, action: :update_billing_month, get_by: [:id]

      define :approve_delegation, action: :approve, get_by: [:id]

      define :prepare_settlement, action: :prepare_settlement, get_by: [:id]
      define :save_delegation_draft, action: :save_draft, get_by: [:id]
      define :edit_settlement, action: :edit_settlement, get_by: [:id]
      define :submit_for_review, action: :submit_for_review, get_by: [:id]
      define :accept_settlement, action: :accept_settlement, get_by: [:id]
      define :return_settlement, action: :return_settlement, get_by: [:id]
      define :cancel_delegation, action: :cancel, get_by: [:id]
      define :destroy_delegation, action: :destroy, get_by: [:id]
      define :detect_dates, action: :detect_dates
      define :notify_admins_about_delegation, action: :notify_admins, args: [:signal]
      define :notify_employee_about_delegation, action: :notify_employee, args: [:signal]

      define :notify_employee_about_cancellation,
        action: :notify_employee_about_cancellation,
        args: [:signal]

      define :notify_admins_about_settlement,
        action: :notify_admins_about_settlement,
        args: [:signal]

      define :notify_employee_about_settlement,
        action: :notify_employee_about_settlement,
        args: [:signal]
    end

    resource DelegationExpense do
      define :get_expense, action: :read, get_by: [:id]
      define :create_expense, action: :create
      define :update_expense, action: :update
      define :complete_expense, action: :complete
      define :destroy_expense, action: :destroy
      define :add_related_document, action: :add_related_document
      define :remove_related_document, action: :remove_related_document
      define :add_statement_document, action: :add_statement_document
      define :remove_statement_document, action: :remove_statement_document
    end

    resource DelegationExpenseRelatedBlob

    resource DelegationReferenceCounter
  end

  tools do
    tool :list_delegations, Delegation, :list do
      annotations title: "List delegations",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List business trip delegations in this company with who travels, where and when, the trip " <>
                    "status, the settlement state and the expenses total. status pending awaits the employer's " <>
                    "approval, in_progress is approved and running or being settled by the employee, " <>
                    "awaiting_signature has a prepared settlement waiting for the employee signature, submitted " <>
                    "is with the employer for review, complete is accepted and closed, and cancelled is void. " <>
                    "settlement_return_reason is set when a submitted settlement was returned for correction. " <>
                    "expenses_total is the sum of expense_amount over the delegation's expenses in " <>
                    "list_delegation_expenses. member_id joins to list_members. Admins see the whole team's " <>
                    "delegations, others only their own. Pass member_id, statuses or ended_before to narrow."

      select [
        :id,
        :reference,
        :title,
        :billing_month,
        :command_date,
        :destination,
        :destination_country,
        :transport_types,
        :purpose,
        :expected_cost,
        :advance_amount,
        :start_date,
        :end_date,
        :detected_start_date,
        :detected_end_date,
        :date_change_reason,
        :status,
        :settlement_sequence,
        :settlement_year,
        :settlement_prepared_at,
        :submitted_at,
        :settlement_return_reason,
        :trip_started_at,
        :trip_ended_at,
        :abroad_started_at,
        :abroad_ended_at,
        :per_diem_claimed,
        :provided_breakfasts,
        :provided_lunches,
        :provided_dinners,
        :lump_sum_nights,
        :local_transport_lump_sum,
        :station_transfers,
        :per_diem_nbp_rate,
        :per_diem_nbp_rate_date,
        :member_id,
        :inserted_at,
        :updated_at
      ]

      load [:expenses_total]
    end

    tool :list_delegation_expenses, DelegationExpense, :read do
      annotations title: "List delegation expenses",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the expenses documented on business trip delegations, with kind, amounts and settlement " <>
                    "method. expense_amount is what the document says, in its currency for foreign expenses; " <>
                    "settlement_amount is the amount settled in PLN, by statement (backed by a bank statement) " <>
                    "or by the NBP rate of nbp_rate_date when settlement_method says so, and both settlement " <>
                    "fields are nil while unsettled. document_number is empty on a draft whose number could not " <>
                    "be read yet. delegation_id joins to list_delegations. Admins see the team's delegation " <>
                    "expenses, others only expenses on their own delegations."

      select [
        :id,
        :kind,
        :original_filename,
        :document_number,
        :expense_amount,
        :settlement_method,
        :settlement_amount,
        :nbp_rate,
        :nbp_rate_date,
        :details,
        :delegation_id,
        :inserted_at,
        :updated_at
      ]
    end
  end

  policies do
    # Declared before the admin bypass so it binds admins too: the plan gates
    # starting a new delegation, not continuing one.
    policy [resource(Delegation), action(:create)] do
      forbid_unless {PlanIncludes, feature: :delegations}
      authorize_if always()
    end

    bypass {ActorRole, role: :admin} do
      authorize_if always()
    end
  end

  authorization do
    authorize :by_default
    require_actor? true
  end
end
