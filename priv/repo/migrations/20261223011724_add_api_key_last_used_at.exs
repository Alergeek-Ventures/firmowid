defmodule Firmowid.Repo.Migrations.AddApiKeyLastUsedAt do
  @moduledoc """
  Adds when a key was last used, and marks the existing keys, whose earlier uses are unknown,
  with the moment recording starts.
  """

  use Ecto.Migration

  def up do
    alter table(:api_keys) do
      add :last_used_at, :utc_datetime_usec
      add :usage_recorded_since, :utc_datetime_usec
    end

    execute "UPDATE api_keys SET usage_recorded_since = now() AT TIME ZONE 'utc'"
  end

  def down do
    alter table(:api_keys) do
      remove :usage_recorded_since
      remove :last_used_at
    end
  end
end
