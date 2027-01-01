defmodule Firmowid.Repo.Migrations.CheckOrganizationOfLinkedSalesInvoices do
  @moduledoc """
  The link of a sales invoice and a transfer belongs to the organization of the invoice. See
  `CheckOrganizationOfLinkedTransactions`.
  """

  use Ecto.Migration

  def up do
    execute("LOCK TABLE sales_invoices IN ACCESS EXCLUSIVE MODE")
    execute("SET LOCAL lock_timeout = '250ms'")
    execute("LOCK TABLE sales_invoices_transactions IN ACCESS EXCLUSIVE MODE")

    execute("""
    ALTER TABLE sales_invoices_transactions
      DROP CONSTRAINT sales_invoices_transactions_sales_invoice_id_fkey,
      ADD CONSTRAINT sales_invoices_transactions_sales_invoice_id_fkey
        FOREIGN KEY (sales_invoice_id, organization_id)
        REFERENCES sales_invoices (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)
  end

  def down do
    execute("""
    ALTER TABLE sales_invoices_transactions
      DROP CONSTRAINT sales_invoices_transactions_sales_invoice_id_fkey,
      ADD CONSTRAINT sales_invoices_transactions_sales_invoice_id_fkey
        FOREIGN KEY (sales_invoice_id)
        REFERENCES sales_invoices (id)
        ON DELETE CASCADE
    """)
  end
end
