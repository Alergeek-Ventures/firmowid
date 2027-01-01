defmodule Firmowid.Repo.Migrations.IndexOrganizationOfCounterparties do
  @moduledoc """
  Gives the foreign key of the next migration its target: a key that includes the organization needs a
  unique index on both columns.

  Without a transaction an interrupted run leaves its index behind, possibly invalid, so the next run
  starts by dropping it.
  """

  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    drop_if_exists index(:counterparties, [:organization_id, :id], concurrently: true)
    create index(:counterparties, [:organization_id, :id], unique: true, concurrently: true)
  end

  def down do
    drop_if_exists index(:counterparties, [:organization_id, :id])
  end
end
