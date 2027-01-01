defmodule Firmowid.Repo.Migrations.CheckOrganizationOfSalesInvoiceParts do
  @moduledoc """
  The lines, settlements, correction shares, forecasts and proposals of a sales invoice belong to its
  organization, and a correction to that of the invoice it corrects. See
  `CheckOrganizationOfTransactions`.
  """

  use Ecto.Migration

  def up do
    execute("LOCK TABLE sales_invoices IN ACCESS EXCLUSIVE MODE")
    execute("SET LOCAL lock_timeout = '250ms'")

    execute("""
    LOCK TABLE sales_invoice_items,
      sales_invoice_settlement_entries,
      sales_invoice_correction_shares,
      sales_invoices_expected_transactions,
      transaction_proposals
      IN ACCESS EXCLUSIVE MODE
    """)

    execute("""
    ALTER TABLE sales_invoices
      DROP CONSTRAINT sales_invoices_corrected_invoice_id_fkey,
      ADD CONSTRAINT sales_invoices_corrected_invoice_id_fkey
        FOREIGN KEY (corrected_invoice_id, organization_id)
        REFERENCES sales_invoices (id, organization_id)
        MATCH SIMPLE ON DELETE RESTRICT NOT VALID
    """)

    execute("""
    ALTER TABLE sales_invoice_items
      DROP CONSTRAINT sales_invoice_items_sales_invoice_id_fkey,
      ADD CONSTRAINT sales_invoice_items_sales_invoice_id_fkey
        FOREIGN KEY (sales_invoice_id, organization_id)
        REFERENCES sales_invoices (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)

    execute("""
    ALTER TABLE sales_invoice_settlement_entries
      DROP CONSTRAINT sales_invoice_settlement_entries_sales_invoice_id_fkey,
      ADD CONSTRAINT sales_invoice_settlement_entries_sales_invoice_id_fkey
        FOREIGN KEY (sales_invoice_id, organization_id)
        REFERENCES sales_invoices (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)

    execute("""
    ALTER TABLE sales_invoice_settlement_entries
      DROP CONSTRAINT sales_invoice_settlement_entries_advance_invoice_id_fkey,
      ADD CONSTRAINT sales_invoice_settlement_entries_advance_invoice_id_fkey
        FOREIGN KEY (advance_invoice_id, organization_id)
        REFERENCES sales_invoices (id, organization_id)
        MATCH SIMPLE ON DELETE SET NULL (advance_invoice_id) NOT VALID
    """)

    execute("""
    ALTER TABLE sales_invoice_correction_shares
      DROP CONSTRAINT sales_invoice_correction_shares_correction_id_fkey,
      ADD CONSTRAINT sales_invoice_correction_shares_correction_id_fkey
        FOREIGN KEY (correction_id, organization_id)
        REFERENCES sales_invoices (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)

    execute("""
    ALTER TABLE sales_invoice_correction_shares
      DROP CONSTRAINT sales_invoice_correction_shares_sales_invoice_id_fkey,
      ADD CONSTRAINT sales_invoice_correction_shares_sales_invoice_id_fkey
        FOREIGN KEY (sales_invoice_id, organization_id)
        REFERENCES sales_invoices (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)

    execute("""
    ALTER TABLE sales_invoices_expected_transactions
      DROP CONSTRAINT sales_invoices_expected_transactions_sales_invoice_id_fkey,
      ADD CONSTRAINT sales_invoices_expected_transactions_sales_invoice_id_fkey
        FOREIGN KEY (sales_invoice_id, organization_id)
        REFERENCES sales_invoices (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)

    execute("""
    ALTER TABLE transaction_proposals
      DROP CONSTRAINT transaction_proposals_sales_invoice_id_fkey,
      ADD CONSTRAINT transaction_proposals_sales_invoice_id_fkey
        FOREIGN KEY (sales_invoice_id, organization_id)
        REFERENCES sales_invoices (id, organization_id)
        MATCH SIMPLE ON DELETE CASCADE NOT VALID
    """)
  end

  def down do
    execute("""
    ALTER TABLE transaction_proposals
      DROP CONSTRAINT transaction_proposals_sales_invoice_id_fkey,
      ADD CONSTRAINT transaction_proposals_sales_invoice_id_fkey
        FOREIGN KEY (sales_invoice_id)
        REFERENCES sales_invoices (id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE sales_invoices_expected_transactions
      DROP CONSTRAINT sales_invoices_expected_transactions_sales_invoice_id_fkey,
      ADD CONSTRAINT sales_invoices_expected_transactions_sales_invoice_id_fkey
        FOREIGN KEY (sales_invoice_id)
        REFERENCES sales_invoices (id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE sales_invoice_correction_shares
      DROP CONSTRAINT sales_invoice_correction_shares_sales_invoice_id_fkey,
      ADD CONSTRAINT sales_invoice_correction_shares_sales_invoice_id_fkey
        FOREIGN KEY (sales_invoice_id)
        REFERENCES sales_invoices (id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE sales_invoice_correction_shares
      DROP CONSTRAINT sales_invoice_correction_shares_correction_id_fkey,
      ADD CONSTRAINT sales_invoice_correction_shares_correction_id_fkey
        FOREIGN KEY (correction_id)
        REFERENCES sales_invoices (id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE sales_invoice_settlement_entries
      DROP CONSTRAINT sales_invoice_settlement_entries_advance_invoice_id_fkey,
      ADD CONSTRAINT sales_invoice_settlement_entries_advance_invoice_id_fkey
        FOREIGN KEY (advance_invoice_id)
        REFERENCES sales_invoices (id) ON DELETE SET NULL
    """)

    execute("""
    ALTER TABLE sales_invoice_settlement_entries
      DROP CONSTRAINT sales_invoice_settlement_entries_sales_invoice_id_fkey,
      ADD CONSTRAINT sales_invoice_settlement_entries_sales_invoice_id_fkey
        FOREIGN KEY (sales_invoice_id)
        REFERENCES sales_invoices (id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE sales_invoice_items
      DROP CONSTRAINT sales_invoice_items_sales_invoice_id_fkey,
      ADD CONSTRAINT sales_invoice_items_sales_invoice_id_fkey
        FOREIGN KEY (sales_invoice_id)
        REFERENCES sales_invoices (id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE sales_invoices
      DROP CONSTRAINT sales_invoices_corrected_invoice_id_fkey,
      ADD CONSTRAINT sales_invoices_corrected_invoice_id_fkey
        FOREIGN KEY (corrected_invoice_id)
        REFERENCES sales_invoices (id) ON DELETE RESTRICT
    """)
  end
end
