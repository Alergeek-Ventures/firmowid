defmodule Firmowid.Payroll do
  @moduledoc """
  Ash domain for payroll and compensation.

  Owns hourly rates, employment contracts, tax declarations and monthly
  payroll facts, and calculates payouts from them.
  """
  use Ash.Domain

  alias Firmowid.Payroll.UserEmploymentContract

  resources do
    resource Firmowid.Payroll.MemberPayrollInput

    resource Firmowid.Payroll.MemberTaxDeclaration do
      define :create_tax_declaration, action: :create
      define :list_tax_declarations, action: :list
      define :correct_tax_declaration, action: :correct
    end

    resource Firmowid.Payroll.UserSalary do
      define :create_salary, action: :create
      define :bulk_create_salaries, action: :bulk_create_salaries, args: [:entries]
      define :list_salaries, action: :list
    end

    resource UserEmploymentContract do
      define :create_employment_contract, action: :create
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
