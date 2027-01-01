defmodule Firmowid.Repo.Migrations.CheckOrganizationOfPayrollMembers do
  @moduledoc """
  Salaries, contracts, payroll data and tax declarations belong to the organization of their member, and
  a salary to that of its contract. See `CheckOrganizationOfSalaryTransfers`.
  """

  use Ecto.Migration

  def up do
    execute("LOCK TABLE members IN ACCESS EXCLUSIVE MODE")
    execute("SET LOCAL lock_timeout = '250ms'")

    execute("""
    LOCK TABLE user_employment_contracts, user_salaries, member_payroll_inputs, member_tax_declarations
      IN ACCESS EXCLUSIVE MODE
    """)

    execute("""
    ALTER TABLE user_employment_contracts
      DROP CONSTRAINT user_employment_contracts_member_id_fkey,
      ADD CONSTRAINT user_employment_contracts_member_id_fkey
        FOREIGN KEY (member_id, organization_id)
        REFERENCES members (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)

    execute("""
    ALTER TABLE user_salaries
      DROP CONSTRAINT user_salaries_member_id_fkey,
      ADD CONSTRAINT user_salaries_member_id_fkey
        FOREIGN KEY (member_id, organization_id)
        REFERENCES members (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)

    execute("""
    ALTER TABLE user_salaries
      DROP CONSTRAINT user_salaries_employment_contract_id_fkey,
      ADD CONSTRAINT user_salaries_employment_contract_id_fkey
        FOREIGN KEY (employment_contract_id, organization_id)
        REFERENCES user_employment_contracts (id, organization_id)
        MATCH SIMPLE NOT VALID
    """)

    execute("""
    ALTER TABLE member_payroll_inputs
      DROP CONSTRAINT member_payroll_inputs_member_id_fkey,
      ADD CONSTRAINT member_payroll_inputs_member_id_fkey
        FOREIGN KEY (member_id, organization_id)
        REFERENCES members (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)

    execute("""
    ALTER TABLE member_tax_declarations
      DROP CONSTRAINT member_tax_declarations_member_id_fkey,
      ADD CONSTRAINT member_tax_declarations_member_id_fkey
        FOREIGN KEY (member_id, organization_id)
        REFERENCES members (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)
  end

  def down do
    execute("""
    ALTER TABLE member_tax_declarations
      DROP CONSTRAINT member_tax_declarations_member_id_fkey,
      ADD CONSTRAINT member_tax_declarations_member_id_fkey
        FOREIGN KEY (member_id)
        REFERENCES members (id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE member_payroll_inputs
      DROP CONSTRAINT member_payroll_inputs_member_id_fkey,
      ADD CONSTRAINT member_payroll_inputs_member_id_fkey
        FOREIGN KEY (member_id)
        REFERENCES members (id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE user_salaries
      DROP CONSTRAINT user_salaries_employment_contract_id_fkey,
      ADD CONSTRAINT user_salaries_employment_contract_id_fkey
        FOREIGN KEY (employment_contract_id)
        REFERENCES user_employment_contracts (id)
    """)

    execute("""
    ALTER TABLE user_salaries
      DROP CONSTRAINT user_salaries_member_id_fkey,
      ADD CONSTRAINT user_salaries_member_id_fkey
        FOREIGN KEY (member_id)
        REFERENCES members (id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE user_employment_contracts
      DROP CONSTRAINT user_employment_contracts_member_id_fkey,
      ADD CONSTRAINT user_employment_contracts_member_id_fkey
        FOREIGN KEY (member_id)
        REFERENCES members (id) ON DELETE CASCADE
    """)
  end
end
