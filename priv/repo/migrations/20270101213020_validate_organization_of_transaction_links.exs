defmodule Firmowid.Repo.Migrations.ValidateOrganizationOfTransactionLinks do
  @moduledoc """
  Checks the links that existed before the constraints of the previous migrations.
  """

  use Ecto.Migration

  def up do
    execute("""
    ALTER TABLE cost_invoices_transactions
      VALIDATE CONSTRAINT cost_invoices_transactions_transaction_id_fkey,
      VALIDATE CONSTRAINT cost_invoices_transactions_cost_invoice_id_fkey,
      VALIDATE CONSTRAINT cost_invoices_transactions_amount_not_negative
    """)

    execute("""
    ALTER TABLE sales_invoices_transactions
      VALIDATE CONSTRAINT sales_invoices_transactions_transaction_id_fkey,
      VALIDATE CONSTRAINT sales_invoices_transactions_sales_invoice_id_fkey
    """)
  end

  def down, do: :ok
end
