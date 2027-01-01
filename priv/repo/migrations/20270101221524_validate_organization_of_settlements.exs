defmodule Firmowid.Repo.Migrations.ValidateOrganizationOfSettlements do
  @moduledoc """
  Checks the rows that existed before the constraints of the previous migrations.
  """

  use Ecto.Migration

  def up do
    execute("""
    ALTER TABLE transactions
      VALIDATE CONSTRAINT transactions_bank_account_id_fkey,
      VALIDATE CONSTRAINT transactions_refunded_transaction_id_fkey
    """)

    execute("""
    ALTER TABLE transaction_proposals
      VALIDATE CONSTRAINT transaction_proposals_transaction_id_fkey,
      VALIDATE CONSTRAINT transaction_proposals_sales_invoice_id_fkey,
      VALIDATE CONSTRAINT transaction_proposals_cost_invoice_id_fkey
    """)

    execute("""
    ALTER TABLE expected_transaction_fulfilments
      VALIDATE CONSTRAINT expected_transaction_fulfilments_transaction_id_fkey,
      VALIDATE CONSTRAINT expected_transaction_fulfilments_expected_transaction_id_fkey
    """)

    execute("""
    ALTER TABLE sales_invoices
      VALIDATE CONSTRAINT sales_invoices_corrected_invoice_id_fkey
    """)

    execute("""
    ALTER TABLE sales_invoice_items
      VALIDATE CONSTRAINT sales_invoice_items_sales_invoice_id_fkey
    """)

    execute("""
    ALTER TABLE sales_invoice_settlement_entries
      VALIDATE CONSTRAINT sales_invoice_settlement_entries_sales_invoice_id_fkey,
      VALIDATE CONSTRAINT sales_invoice_settlement_entries_advance_invoice_id_fkey
    """)

    execute("""
    ALTER TABLE sales_invoice_correction_shares
      VALIDATE CONSTRAINT sales_invoice_correction_shares_correction_id_fkey,
      VALIDATE CONSTRAINT sales_invoice_correction_shares_sales_invoice_id_fkey
    """)

    execute("""
    ALTER TABLE sales_invoices_expected_transactions
      VALIDATE CONSTRAINT sales_invoices_expected_transactions_sales_invoice_id_fkey,
      VALIDATE CONSTRAINT sales_invoices_expected_transactions_expected_fkey
    """)

    execute("""
    ALTER TABLE expected_transactions
      VALIDATE CONSTRAINT expected_transactions_bank_account_id_fkey
    """)
  end

  def down, do: :ok
end
