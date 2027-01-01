defmodule Firmowid.Repo.Migrations.CheckOrganizationOfLinkedCostInvoices do
  @moduledoc """
  The link of a cost invoice and a transfer belongs to the organization of the invoice, and the part of
  the invoice it pays is never negative. See `CheckOrganizationOfLinkedTransactions`.
  """

  use Ecto.Migration

  def up do
    execute("LOCK TABLE cost_invoices IN ACCESS EXCLUSIVE MODE")
    execute("SET LOCAL lock_timeout = '250ms'")
    execute("LOCK TABLE cost_invoices_transactions IN ACCESS EXCLUSIVE MODE")

    execute("""
    ALTER TABLE cost_invoices_transactions
      DROP CONSTRAINT cost_invoices_transactions_cost_invoice_id_fkey,
      ADD CONSTRAINT cost_invoices_transactions_cost_invoice_id_fkey
        FOREIGN KEY (cost_invoice_id, organization_id)
        REFERENCES cost_invoices (id, organization_id)
        MATCH FULL ON DELETE CASCADE NOT VALID
    """)

    create constraint(
             :cost_invoices_transactions,
             :cost_invoices_transactions_amount_not_negative,
             check: "(amount).amount >= 0",
             validate: false
           )
  end

  def down do
    drop constraint(
           :cost_invoices_transactions,
           :cost_invoices_transactions_amount_not_negative
         )

    execute("""
    ALTER TABLE cost_invoices_transactions
      DROP CONSTRAINT cost_invoices_transactions_cost_invoice_id_fkey,
      ADD CONSTRAINT cost_invoices_transactions_cost_invoice_id_fkey
        FOREIGN KEY (cost_invoice_id)
        REFERENCES cost_invoices (id)
        ON DELETE CASCADE
    """)
  end
end
