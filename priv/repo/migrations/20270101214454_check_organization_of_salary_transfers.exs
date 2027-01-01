defmodule Firmowid.Repo.Migrations.CheckOrganizationOfSalaryTransfers do
  @moduledoc """
  A transfer that pays a salary, and a proposal of one, belong to the organization of the member.

  Written by hand, because the generated migration checks the existing rows while it holds the locks.
  `NOT VALID` checks new rows at once and leaves the existing ones to
  `ValidateOrganizationOfPayroll`. The migration waits up to 5 s for the busiest table and then only
  250 ms for the others, less than the 1 s after which PostgreSQL looks for a deadlock. So when other
  code locks them the other way round, the migration gives up and the next deploy runs it again.
  """

  use Ecto.Migration

  def up do
    execute("LOCK TABLE transactions IN ACCESS EXCLUSIVE MODE")
    execute("SET LOCAL lock_timeout = '250ms'")

    execute("""
    LOCK TABLE transaction_proposals, members
      IN ACCESS EXCLUSIVE MODE
    """)

    execute("""
    ALTER TABLE transactions
      DROP CONSTRAINT transactions_salary_member_id_fkey,
      ADD CONSTRAINT transactions_salary_member_id_fkey
        FOREIGN KEY (salary_member_id, organization_id)
        REFERENCES members (id, organization_id)
        MATCH SIMPLE ON DELETE SET NULL (salary_member_id) NOT VALID
    """)

    execute("""
    ALTER TABLE transaction_proposals
      DROP CONSTRAINT transaction_proposals_salary_member_id_fkey,
      ADD CONSTRAINT transaction_proposals_salary_member_id_fkey
        FOREIGN KEY (salary_member_id, organization_id)
        REFERENCES members (id, organization_id)
        MATCH SIMPLE ON DELETE SET NULL (salary_member_id) NOT VALID
    """)
  end

  def down do
    execute("""
    ALTER TABLE transaction_proposals
      DROP CONSTRAINT transaction_proposals_salary_member_id_fkey,
      ADD CONSTRAINT transaction_proposals_salary_member_id_fkey
        FOREIGN KEY (salary_member_id)
        REFERENCES members (id) ON DELETE SET NULL
    """)

    execute("""
    ALTER TABLE transactions
      DROP CONSTRAINT transactions_salary_member_id_fkey,
      ADD CONSTRAINT transactions_salary_member_id_fkey
        FOREIGN KEY (salary_member_id)
        REFERENCES members (id) ON DELETE SET NULL
    """)
  end
end
