defmodule Firmowid.Repo.Migrations.IndexSourceChecksumOnBlobs do
  @moduledoc """
  Indexes the checksum of the sent file, looked up at every upload.
  """

  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    create index(:blobs, [:organization_id, :source_checksum], concurrently: true)
  end

  def down do
    drop_if_exists index(:blobs, [:organization_id, :source_checksum])
  end
end
