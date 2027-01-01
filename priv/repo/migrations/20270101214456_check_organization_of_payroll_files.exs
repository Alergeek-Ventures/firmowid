defmodule Firmowid.Repo.Migrations.CheckOrganizationOfPayrollFiles do
  @moduledoc """
  Contracts, payroll data and tax declarations belong to the organization of their file. See
  `CheckOrganizationOfSalaryTransfers`.
  """

  use Ecto.Migration

  def up do
    execute("LOCK TABLE blobs IN ACCESS EXCLUSIVE MODE")
    execute("SET LOCAL lock_timeout = '250ms'")

    execute("""
    LOCK TABLE user_employment_contracts, member_payroll_inputs, member_tax_declarations
      IN ACCESS EXCLUSIVE MODE
    """)

    execute("""
    ALTER TABLE user_employment_contracts
      DROP CONSTRAINT user_employment_contracts_blob_id_fkey,
      ADD CONSTRAINT user_employment_contracts_blob_id_fkey
        FOREIGN KEY (blob_id, organization_id)
        REFERENCES blobs (id, organization_id)
        MATCH SIMPLE NOT VALID
    """)

    execute("""
    ALTER TABLE member_payroll_inputs
      DROP CONSTRAINT member_payroll_inputs_source_blob_id_fkey,
      ADD CONSTRAINT member_payroll_inputs_source_blob_id_fkey
        FOREIGN KEY (source_blob_id, organization_id)
        REFERENCES blobs (id, organization_id)
        MATCH SIMPLE ON DELETE SET NULL (source_blob_id) NOT VALID
    """)

    execute("""
    ALTER TABLE member_tax_declarations
      DROP CONSTRAINT member_tax_declarations_source_blob_id_fkey,
      ADD CONSTRAINT member_tax_declarations_source_blob_id_fkey
        FOREIGN KEY (source_blob_id, organization_id)
        REFERENCES blobs (id, organization_id)
        MATCH SIMPLE ON DELETE SET NULL (source_blob_id) NOT VALID
    """)
  end

  def down do
    execute("""
    ALTER TABLE member_tax_declarations
      DROP CONSTRAINT member_tax_declarations_source_blob_id_fkey,
      ADD CONSTRAINT member_tax_declarations_source_blob_id_fkey
        FOREIGN KEY (source_blob_id)
        REFERENCES blobs (id) ON DELETE SET NULL
    """)

    execute("""
    ALTER TABLE member_payroll_inputs
      DROP CONSTRAINT member_payroll_inputs_source_blob_id_fkey,
      ADD CONSTRAINT member_payroll_inputs_source_blob_id_fkey
        FOREIGN KEY (source_blob_id)
        REFERENCES blobs (id) ON DELETE SET NULL
    """)

    execute("""
    ALTER TABLE user_employment_contracts
      DROP CONSTRAINT user_employment_contracts_blob_id_fkey,
      ADD CONSTRAINT user_employment_contracts_blob_id_fkey
        FOREIGN KEY (blob_id)
        REFERENCES blobs (id)
    """)
  end
end
