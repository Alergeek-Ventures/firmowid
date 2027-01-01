defmodule Firmowid.Repo.Migrations.CheckOrganizationOfTransactions do
  @moduledoc """
  A transaction belongs to the organization of its bank account and of the transfer it refunds, and its
  proposals and fulfilled forecasts belong to the organization of the transaction.

  Written by hand, because the generated migration checks the existing rows while it holds the locks.
  `NOT VALID` checks new rows at once and leaves the existing ones to
  `ValidateOrganizationOfSettlements`. The migration waits up to 5 s for the busiest table and then only
  250 ms for the others, less than the 1 s after which PostgreSQL looks for a deadlock. So when other
  code locks them the other way round, the migration gives up and the next deploy runs it again.
  """

  use Ecto.Migration

  def up do
    execute("LOCK TABLE transactions IN ACCESS EXCLUSIVE MODE")
    execute("SET LOCAL lock_timeout = '250ms'")

    execute("""
    LOCK TABLE bank_accounts,
      transaction_proposals,
      expected_transaction_fulfilments
      IN ACCESS EXCLUSIVE MODE
    """)

    execute("""
    ALTER TABLE transactions
      DROP CONSTRAINT transactions_bank_account_id_fkey,
      ADD CONSTRAINT transactions_bank_account_id_fkey
        FOREIGN KEY (bank_account_id, organization_id)
        REFERENCES bank_accounts (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)

    execute("""
    ALTER TABLE transactions
      DROP CONSTRAINT transactions_refunded_transaction_id_fkey,
      ADD CONSTRAINT transactions_refunded_transaction_id_fkey
        FOREIGN KEY (refunded_transaction_id, organization_id)
        REFERENCES transactions (id, organization_id)
        MATCH SIMPLE ON DELETE SET NULL (refunded_transaction_id) NOT VALID
    """)

    execute("""
    ALTER TABLE transaction_proposals
      DROP CONSTRAINT transaction_proposals_transaction_id_fkey,
      ADD CONSTRAINT transaction_proposals_transaction_id_fkey
        FOREIGN KEY (transaction_id, organization_id)
        REFERENCES transactions (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)

    execute("""
    ALTER TABLE expected_transaction_fulfilments
      DROP CONSTRAINT expected_transaction_fulfilments_transaction_id_fkey,
      ADD CONSTRAINT expected_transaction_fulfilments_transaction_id_fkey
        FOREIGN KEY (transaction_id, organization_id)
        REFERENCES transactions (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)
  end

  def down do
    execute("""
    ALTER TABLE expected_transaction_fulfilments
      DROP CONSTRAINT expected_transaction_fulfilments_transaction_id_fkey,
      ADD CONSTRAINT expected_transaction_fulfilments_transaction_id_fkey
        FOREIGN KEY (transaction_id)
        REFERENCES transactions (id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE transaction_proposals
      DROP CONSTRAINT transaction_proposals_transaction_id_fkey,
      ADD CONSTRAINT transaction_proposals_transaction_id_fkey
        FOREIGN KEY (transaction_id)
        REFERENCES transactions (id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE transactions
      DROP CONSTRAINT transactions_refunded_transaction_id_fkey,
      ADD CONSTRAINT transactions_refunded_transaction_id_fkey
        FOREIGN KEY (refunded_transaction_id)
        REFERENCES transactions (id) ON DELETE SET NULL
    """)

    execute("""
    ALTER TABLE transactions
      DROP CONSTRAINT transactions_bank_account_id_fkey,
      ADD CONSTRAINT transactions_bank_account_id_fkey
        FOREIGN KEY (bank_account_id)
        REFERENCES bank_accounts (id) ON DELETE CASCADE
    """)
  end
end
