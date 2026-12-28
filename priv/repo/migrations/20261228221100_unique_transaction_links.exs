defmodule Firmowid.Repo.Migrations.UniqueTransactionLinks do
  @moduledoc """
  Allows a transfer to be linked to a cost invoice, and to a sales invoice, only once.

  The indexes come from `mix ash_postgres.generate_migrations`. The statement before them is written
  by hand: an earlier migration removed the copies of cost invoice links, and nothing stopped a new
  copy from appearing since, so the same rule runs once more here (the oldest link of a pair stays).
  A link of a sales invoice also holds the amount that pays it, so a copy of one is not removed: the
  index then fails to build and the migration changes nothing.
  """

  use Ecto.Migration

  def up do
    execute("""
    DELETE FROM cost_invoices_transactions
    WHERE id IN (
      SELECT id
      FROM (
        SELECT id,
               row_number() OVER (
                 PARTITION BY organization_id, cost_invoice_id, transaction_id
                 ORDER BY inserted_at, id::text
               ) AS copy
        FROM cost_invoices_transactions
      ) AS links
      WHERE copy > 1
    )
    """)

    create unique_index(
             :cost_invoices_transactions,
             [:organization_id, :cost_invoice_id, :transaction_id],
             name: "cost_invoices_transactions_unique_link_index"
           )

    create unique_index(
             :sales_invoices_transactions,
             [:organization_id, :sales_invoice_id, :transaction_id],
             name: "sales_invoices_transactions_unique_link_index"
           )
  end

  def down do
    drop_if_exists unique_index(
                     :sales_invoices_transactions,
                     [:organization_id, :sales_invoice_id, :transaction_id],
                     name: "sales_invoices_transactions_unique_link_index"
                   )

    drop_if_exists unique_index(
                     :cost_invoices_transactions,
                     [:organization_id, :cost_invoice_id, :transaction_id],
                     name: "cost_invoices_transactions_unique_link_index"
                   )
  end
end
