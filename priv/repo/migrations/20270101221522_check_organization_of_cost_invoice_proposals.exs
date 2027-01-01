defmodule Firmowid.Repo.Migrations.CheckOrganizationOfCostInvoiceProposals do
  @moduledoc """
  A proposal to link a cost invoice belongs to the organization of the invoice. See
  `CheckOrganizationOfTransactions`.
  """

  use Ecto.Migration

  def up do
    execute("LOCK TABLE cost_invoices IN ACCESS EXCLUSIVE MODE")
    execute("SET LOCAL lock_timeout = '250ms'")

    execute("""
    LOCK TABLE transaction_proposals
      IN ACCESS EXCLUSIVE MODE
    """)

    execute("""
    ALTER TABLE transaction_proposals
      DROP CONSTRAINT transaction_proposals_cost_invoice_id_fkey,
      ADD CONSTRAINT transaction_proposals_cost_invoice_id_fkey
        FOREIGN KEY (cost_invoice_id, organization_id)
        REFERENCES cost_invoices (id, organization_id)
        MATCH SIMPLE ON DELETE CASCADE NOT VALID
    """)
  end

  def down do
    execute("""
    ALTER TABLE transaction_proposals
      DROP CONSTRAINT transaction_proposals_cost_invoice_id_fkey,
      ADD CONSTRAINT transaction_proposals_cost_invoice_id_fkey
        FOREIGN KEY (cost_invoice_id)
        REFERENCES cost_invoices (id) ON DELETE CASCADE
    """)
  end
end
