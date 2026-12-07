defmodule Firmowid.Core.Member.Persistence do
  @moduledoc "PostgreSQL configuration for members."
  use Spark.Dsl.Fragment, of: Ash.Resource, data_layer: AshPostgres.DataLayer

  postgres do
    table "members"
    repo Firmowid.Repo

    references do
      # Backstop for an account deleted without the explicit detach; it keeps the
      # membership but cannot archive it.
      reference :user, on_delete: :nilify
      reference :avatar_blob, on_delete: :nilify
    end
  end
end
