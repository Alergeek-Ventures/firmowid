defmodule Firmowid.Repo.Migrations.IndexOrganizationOfBankAccounts do
  @moduledoc """
  Gives the foreign keys of the next migrations their target: a key that includes the organization
  needs a unique index on both columns. Invoices and transactions already have one.

  Without a transaction an interrupted run leaves its indexes behind, the last one possibly invalid, so
  the next run starts by dropping them.
  """

  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    drop_if_exists index(:bank_accounts, [:organization_id, :id], concurrently: true)
    create index(:bank_accounts, [:organization_id, :id], unique: true, concurrently: true)

    drop_if_exists index(:expected_transactions, [:organization_id, :id], concurrently: true)

    create index(:expected_transactions, [:organization_id, :id],
             unique: true,
             concurrently: true
           )
  end

  def down do
    drop_if_exists index(:expected_transactions, [:organization_id, :id])

    drop_if_exists index(:bank_accounts, [:organization_id, :id])
  end
end
