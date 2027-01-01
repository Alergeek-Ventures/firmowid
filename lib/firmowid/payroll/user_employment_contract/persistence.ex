defmodule Firmowid.Payroll.UserEmploymentContract.Persistence do
  @moduledoc "PostgreSQL configuration for employment contracts."
  use Spark.Dsl.Fragment, of: Ash.Resource, data_layer: AshPostgres.DataLayer

  postgres do
    table "user_employment_contracts"
    repo Firmowid.Repo

    references do
      reference :member, match_tenant?: true, on_delete: :delete
      reference :blob, match_tenant?: true
    end

    custom_indexes do
      # The target of references with `match_tenant?`.
      index [:id], unique: true, concurrently: true
    end
  end
end
