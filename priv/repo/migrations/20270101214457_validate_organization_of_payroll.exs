defmodule Firmowid.Repo.Migrations.ValidateOrganizationOfPayroll do
  @moduledoc """
  Checks the rows that existed before the constraints of the previous migrations.
  """

  use Ecto.Migration

  def up do
    execute("""
    ALTER TABLE transactions
      VALIDATE CONSTRAINT transactions_salary_member_id_fkey
    """)

    execute("""
    ALTER TABLE transaction_proposals
      VALIDATE CONSTRAINT transaction_proposals_salary_member_id_fkey
    """)

    execute("""
    ALTER TABLE user_employment_contracts
      VALIDATE CONSTRAINT user_employment_contracts_member_id_fkey,
      VALIDATE CONSTRAINT user_employment_contracts_blob_id_fkey
    """)

    execute("""
    ALTER TABLE user_salaries
      VALIDATE CONSTRAINT user_salaries_member_id_fkey,
      VALIDATE CONSTRAINT user_salaries_employment_contract_id_fkey
    """)

    execute("""
    ALTER TABLE member_payroll_inputs
      VALIDATE CONSTRAINT member_payroll_inputs_member_id_fkey,
      VALIDATE CONSTRAINT member_payroll_inputs_source_blob_id_fkey
    """)

    execute("""
    ALTER TABLE member_tax_declarations
      VALIDATE CONSTRAINT member_tax_declarations_member_id_fkey,
      VALIDATE CONSTRAINT member_tax_declarations_source_blob_id_fkey
    """)
  end

  def down, do: :ok
end
