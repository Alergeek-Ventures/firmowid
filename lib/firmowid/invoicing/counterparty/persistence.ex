defmodule Firmowid.Invoicing.Counterparty.Persistence do
  @moduledoc "PostgreSQL configuration for counterparties."
  use Spark.Dsl.Fragment, of: Ash.Resource, data_layer: AshPostgres.DataLayer

  postgres do
    table "counterparties"
    repo Firmowid.Repo

    references do
      # A merged one is an empty pointer, so it goes with the counterparty it points at.
      reference :merged_into, on_delete: :delete, index?: true
    end

    custom_indexes do
      # The target of references with `match_tenant?`.
      index [:id], unique: true, concurrently: true
    end
  end
end
