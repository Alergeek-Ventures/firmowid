defmodule Firmowid.Repo.Migrations.CheckOrganizationOfExpectedTransactions do
  @moduledoc """
  A forecast belongs to the organization of its bank account, and what fulfils it or causes it belongs to
  the organization of the forecast. See `CheckOrganizationOfTransactions`.
  """

  use Ecto.Migration

  def up do
    execute("LOCK TABLE expected_transactions IN ACCESS EXCLUSIVE MODE")
    execute("SET LOCAL lock_timeout = '250ms'")

    execute("""
    LOCK TABLE bank_accounts,
      expected_transaction_fulfilments,
      sales_invoices_expected_transactions
      IN ACCESS EXCLUSIVE MODE
    """)

    execute("""
    ALTER TABLE expected_transactions
      DROP CONSTRAINT expected_transactions_bank_account_id_fkey,
      ADD CONSTRAINT expected_transactions_bank_account_id_fkey
        FOREIGN KEY (bank_account_id, organization_id)
        REFERENCES bank_accounts (id, organization_id)
        MATCH SIMPLE ON DELETE CASCADE NOT VALID
    """)

    execute("""
    ALTER TABLE expected_transaction_fulfilments
      DROP CONSTRAINT expected_transaction_fulfilments_expected_transaction_id_fkey,
      ADD CONSTRAINT expected_transaction_fulfilments_expected_transaction_id_fkey
        FOREIGN KEY (expected_transaction_id, organization_id)
        REFERENCES expected_transactions (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)

    execute("""
    ALTER TABLE sales_invoices_expected_transactions
      DROP CONSTRAINT sales_invoices_expected_transactions_expected_fkey,
      ADD CONSTRAINT sales_invoices_expected_transactions_expected_fkey
        FOREIGN KEY (expected_transaction_id, organization_id)
        REFERENCES expected_transactions (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)
  end

  def down do
    execute("""
    ALTER TABLE sales_invoices_expected_transactions
      DROP CONSTRAINT sales_invoices_expected_transactions_expected_fkey,
      ADD CONSTRAINT sales_invoices_expected_transactions_expected_fkey
        FOREIGN KEY (expected_transaction_id)
        REFERENCES expected_transactions (id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE expected_transaction_fulfilments
      DROP CONSTRAINT expected_transaction_fulfilments_expected_transaction_id_fkey,
      ADD CONSTRAINT expected_transaction_fulfilments_expected_transaction_id_fkey
        FOREIGN KEY (expected_transaction_id)
        REFERENCES expected_transactions (id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE expected_transactions
      DROP CONSTRAINT expected_transactions_bank_account_id_fkey,
      ADD CONSTRAINT expected_transactions_bank_account_id_fkey
        FOREIGN KEY (bank_account_id)
        REFERENCES bank_accounts (id) ON DELETE CASCADE
    """)
  end
end
