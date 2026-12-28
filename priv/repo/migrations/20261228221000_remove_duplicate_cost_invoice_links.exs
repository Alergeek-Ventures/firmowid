defmodule Firmowid.Repo.Migrations.RemoveDuplicateCostInvoiceLinks do
  @moduledoc """
  Keeps the oldest link of each cost invoice and transaction that are linked more than once, so the
  next migration can allow a pair only once. A link holds nothing but the pair, its organization and
  its timestamps, so the copies removed say nothing of their own.

  Only links of cost invoices are removed. One of a sales invoice also holds the amount that pays it,
  so a copy of it could say something else.

  Ash generates only the changes of the schema, so this is written by hand.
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
  end

  # The removed rows were copies of the ones kept, so there is nothing to bring back.
  def down, do: :ok
end
