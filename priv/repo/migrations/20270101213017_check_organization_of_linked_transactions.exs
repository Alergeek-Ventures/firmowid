defmodule Firmowid.Repo.Migrations.CheckOrganizationOfLinkedTransactions do
  @moduledoc """
  The link of an invoice and a transfer belongs to the organization of the transfer.

  Written by hand: the keys exist since the baseline, without the organization and unknown to Ash, so
  what it generates would add a second constraint of the same name. `NOT VALID` checks new rows at once
  and leaves the existing ones to `ValidateOrganizationOfTransactionLinks`, which does not block
  writes.

  Replacing a key locks the table it points at, so each such table has its own migration. It is locked
  first, in the order in which linking a transfer locks them. Code that locks them the other way round
  would wait for the migration and the migration for it, until PostgreSQL ends either after 1 s. So the
  migration waits for the links only 250 ms and then gives up; the next deploy runs it again.
  """

  use Ecto.Migration

  def up do
    execute("LOCK TABLE transactions IN ACCESS EXCLUSIVE MODE")
    execute("SET LOCAL lock_timeout = '250ms'")

    execute(
      "LOCK TABLE cost_invoices_transactions, sales_invoices_transactions IN ACCESS EXCLUSIVE MODE"
    )

    execute("""
    ALTER TABLE cost_invoices_transactions
      DROP CONSTRAINT cost_invoices_transactions_transaction_id_fkey,
      ADD CONSTRAINT cost_invoices_transactions_transaction_id_fkey
        FOREIGN KEY (transaction_id, organization_id)
        REFERENCES transactions (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)

    execute("""
    ALTER TABLE sales_invoices_transactions
      DROP CONSTRAINT sales_invoices_transactions_transaction_id_fkey,
      ADD CONSTRAINT sales_invoices_transactions_transaction_id_fkey
        FOREIGN KEY (transaction_id, organization_id)
        REFERENCES transactions (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)
  end

  def down do
    execute("""
    ALTER TABLE sales_invoices_transactions
      DROP CONSTRAINT sales_invoices_transactions_transaction_id_fkey,
      ADD CONSTRAINT sales_invoices_transactions_transaction_id_fkey
        FOREIGN KEY (transaction_id)
        REFERENCES transactions (id)
        ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE cost_invoices_transactions
      DROP CONSTRAINT cost_invoices_transactions_transaction_id_fkey,
      ADD CONSTRAINT cost_invoices_transactions_transaction_id_fkey
        FOREIGN KEY (transaction_id)
        REFERENCES transactions (id)
        ON DELETE CASCADE
    """)
  end
end
