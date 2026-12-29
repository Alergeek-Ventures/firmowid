defmodule Firmowid.TestQueries do
  @moduledoc """
  Counts the database queries of each test for `Firmowid.TestReport`.

  A query belongs to the test whose process issued it, or started the process that did (its
  `$callers`): a LiveView, a task. A query from any other process belongs to the running test when
  that test shares its connection (`async: false`). Queries issued before the test's sandbox is set
  up, as in `setup_all`, are not counted.
  """

  @table __MODULE__
  @query_event [:firmowid, :repo, :query]
  # Tests of races ask Postgres in a loop whether the other side waits for a lock yet. How often
  # depends on the machine, and it is not the application's work.
  @lock_polls ["pg_blocking_pids", "pg_locks", "pg_stat_activity"]

  @doc "Starts counting. The calling process owns the counts."
  @spec start() :: :ok
  def start do
    :ets.new(@table, [:named_table, :public, write_concurrency: true])
    :ok = :telemetry.attach(@table, @query_event, &__MODULE__.handle_query/4, nil)
  end

  @doc "Stops counting."
  @spec stop() :: :ok
  def stop, do: :telemetry.detach(@table)

  @doc "Counts the queries of the calling test from now on. Does nothing unless counting was started."
  @spec track(map()) :: :ok
  def track(tags) do
    if :ets.whereis(@table) != :undefined do
      test = {tags.module, tags.test}
      :ets.insert(@table, [{{:count, test}, 0}, {{:test, self()}, test}])
      if !tags[:async], do: :ets.insert(@table, {:shared, test})
    end

    :ok
  end

  @doc "The number of queries of a test, or `nil` for a test that uses no database."
  @spec count(module(), atom()) :: non_neg_integer() | nil
  def count(module, test), do: lookup({:count, {module, test}})

  @doc false
  def handle_query(_event, _measurements, %{query: query}, _config) do
    test =
      Enum.find_value([self() | Process.get(:"$callers", [])], &lookup({:test, &1})) ||
        lookup(:shared)

    if test && !String.contains?(query, @lock_polls),
      do: :ets.update_counter(@table, {:count, test}, 1)

    :ok
  end

  defp lookup(key) do
    case :ets.lookup(@table, key) do
      [{^key, value}] -> value
      [] -> nil
    end
  end
end
