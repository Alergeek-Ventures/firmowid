defmodule Firmowid.Payroll do
  @moduledoc """
  Ash domain for payroll and compensation.

  Owns hourly rates, employment contracts, tax declarations and monthly
  payroll facts, and calculates payouts from them.
  """
  use Ash.Domain, extensions: [AshAi]

  alias Firmowid.Payroll.MemberPayrollInput
  alias Firmowid.Payroll.MemberTaxDeclaration
  alias Firmowid.Payroll.UserEmploymentContract
  alias Firmowid.Payroll.UserSalary

  tools do
    tool :list_salaries, UserSalary, :list do
      annotations title: "List salary rates",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List hourly salary rates of members with when each rate started and ended. hourly_rate is the " <>
                    "rate in force from starts_at until ends_at, the start of the next rate of the same member " <>
                    "(nil while it is the latest). member_id joins to list_members and employment_contract_id to " <>
                    "list_employment_contracts when the rate came from a contract. Only admins can read salary " <>
                    "rates; other roles get no rows here, even for themselves. Pass member_id or active_at to " <>
                    "narrow to the rate in force on a date."

      select [
        :id,
        :hourly_rate,
        :starts_at,
        :member_id,
        :employment_contract_id,
        :inserted_at,
        :updated_at
      ]

      load [:ends_at]
    end

    tool :list_employment_contracts, UserEmploymentContract, :list do
      annotations title: "List employment contracts",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List employment and civil contracts of members with type, position, salary, payout day and " <>
                    "signing status. status pending_signature has not been signed yet, signed is signed but not " <>
                    "yet in force, and active is in force; starts_at is the first day in force and signed_at " <>
                    "when it was signed. contract_type is uop (employment contract), b2b, uz (mandate contract) " <>
                    "or uod (specific work contract), and hourly_rate_confirmed says whether an hourly rate was " <>
                    "confirmed on the contract. salary is the monthly amount on the contract. member_id joins to " <>
                    "list_members. Admins see everyone's contracts, a member also their own; other roles see " <>
                    "none of the others."

      select [
        :id,
        :salary,
        :starts_at,
        :signed_at,
        :hourly_rate_confirmed,
        :payout_day,
        :payout_month_offset,
        :contract_type,
        :position,
        :status,
        :member_id,
        :inserted_at,
        :updated_at
      ]
    end

    tool :list_payroll_inputs, MemberPayrollInput, :list do
      annotations title: "List payroll inputs",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List the monthly payroll facts recorded for a member: documented gross, payout date and the " <>
                    "prior income and contribution bases the payroll calculation starts from. salary_month is " <>
                    "the first day of the month the facts describe, and payout_date_basis planned means the date " <>
                    "is expected while actual means it already happened. prior_taxable_income, prior_social_base " <>
                    "and prior_exempt_income are what the member earned earlier in the year or before this " <>
                    "employment, employer_ppk_income and employer_ppk_date are the employer PPK contribution " <>
                    "facts, and single_payment, standard_pay and insurance_unchanged are calculation switches. " <>
                    "member_id joins to list_members. Admins see everyone's facts, a member also their own."

      select [
        :id,
        :salary_month,
        :payout_date,
        :payout_date_basis,
        :gross,
        :prior_taxable_income,
        :prior_social_base,
        :prior_exempt_income,
        :employer_ppk_income,
        :employer_ppk_date,
        :single_payment,
        :standard_pay,
        :insurance_unchanged,
        :member_id,
        :inserted_at,
        :updated_at
      ]
    end

    tool :list_tax_declarations, MemberTaxDeclaration, :list do
      annotations title: "List tax declarations",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "List members' tax declarations (PIT-2 and relief choices) with when each was received and from " <>
                    "when it applies. applies_from is the first day the declaration counts, and a later row for " <>
                    "the same member supersedes earlier ones from its applies_from on. pit2 is the tax reducing " <>
                    "amount tier (none, one_twelfth, one_twenty_fourth or one_thirty_sixth of the yearly amount), " <>
                    "employee_costs standard or elevated monthly costs, pit0 the zero PIT relief used or none, " <>
                    "tax_mode standard, the higher rate or no_advance (no monthly advance), and preferential the " <>
                    "joint or single preferential settlement choice. youth_relief, student with student_until, " <>
                    "other_employment, own_employer, sickness and copyright_costs are relief and context flags, " <>
                    "and ppk with ppk_employee_rate is the employee pension plan choice. member_id joins to " <>
                    "list_members. Admins see everyone's declarations, a member also their own."

      select [
        :id,
        :received_on,
        :applies_from,
        :tax_residency,
        :pit2,
        :employee_costs,
        :youth_relief,
        :pit0,
        :tax_mode,
        :request_year,
        :preferential,
        :student,
        :student_until,
        :other_employment,
        :own_employer,
        :sickness,
        :copyright_costs,
        :ppk,
        :ppk_employee_rate,
        :member_id,
        :inserted_at,
        :updated_at
      ]
    end
  end

  resources do
    resource MemberPayrollInput

    resource MemberTaxDeclaration do
      define :create_tax_declaration, action: :create
      define :list_tax_declarations, action: :list
      define :correct_tax_declaration, action: :correct
    end

    resource UserSalary do
      define :create_salary, action: :create
      define :bulk_create_salaries, action: :bulk_create_salaries, args: [:entries]
      define :record_contract_rate, action: :record_contract_rate
      define :list_salaries, action: :list
    end

    resource UserEmploymentContract do
      define :create_employment_contract, action: :create
      define :add_employment_contract_by_hand, action: :add_by_hand
      define :attach_employment_contract_document, action: :attach_document
      define :list_employment_contracts, action: :list
      define :get_employment_contract, action: :read, get_by: [:id]

      define :load_pending_contract,
        action: :load_pending_contract,
        args: [:member_id],
        get?: true,
        not_found_error?: false

      define :load_current_contract,
        action: :load_current_contract,
        args: [:member_id],
        get?: true,
        not_found_error?: false

      define :update_employment_contract, action: :update
      define :submit_signed, action: :submit_signed, args: [:upload_path, :upload_filename]
      define :activate, action: :activate
      define :remind_employee, action: :remind_employee, args: [:about, :record_id]
    end
  end

  authorization do
    authorize :by_default
    require_actor? true
  end

  @doc """
  Whether the membership still takes part in the payroll of `month`.

  A membership takes part in the month it was archived in, and none after it,
  whether or not its account still exists; an active membership always does.
  """
  @spec paid_in_month?(Firmowid.Core.Member.t(), Date.t()) :: boolean()
  def paid_in_month?(%{archived_at: nil}, _month), do: true

  def paid_in_month?(%{archived_at: archived_at}, month) do
    Date.compare(month, Date.beginning_of_month(archived_at)) != :gt
  end
end
