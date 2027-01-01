defmodule Firmowid.Repo.Migrations.IndexOrganizationOfLinkedRecords do
  @moduledoc """
  Gives the foreign keys of the next migrations their target: a key that includes the organization
  needs a unique index on both columns.

  Without a transaction an interrupted run leaves its indexes behind, the last one possibly invalid, so
  the next run starts by dropping them.
  """

  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    drop_if_exists index(:cost_invoices, [:organization_id, :id], concurrently: true)
    create index(:cost_invoices, [:organization_id, :id], unique: true, concurrently: true)

    drop_if_exists index(:transactions, [:organization_id, :id], concurrently: true)
    create index(:transactions, [:organization_id, :id], unique: true, concurrently: true)

    drop_if_exists index(:sales_invoices, [:organization_id, :id], concurrently: true)
    create index(:sales_invoices, [:organization_id, :id], unique: true, concurrently: true)
  end

  def down do
    drop_if_exists index(:sales_invoices, [:organization_id, :id])

    drop_if_exists index(:transactions, [:organization_id, :id])

    drop_if_exists index(:cost_invoices, [:organization_id, :id])
  end
end
