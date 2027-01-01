defmodule Firmowid.Repo.Migrations.AddSourceChecksumToBlobs do
  @moduledoc """
  Adds the checksum of the file as it was sent, kept beside the one of the stored bytes.
  """

  use Ecto.Migration

  def up do
    alter table(:blobs) do
      add :source_checksum, :text
    end
  end

  def down do
    alter table(:blobs) do
      remove :source_checksum
    end
  end
end
