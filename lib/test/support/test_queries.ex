defmodule Firmowid.TestQueries do
  @moduledoc """
  Counts the database queries of each test, and the size of their SQL text, for `Firmowid.TestReport`.

  Ash writes a calculation out in every place that uses it, so calculations built on each other can
  make one query hundreds of kilobytes long. Building such a text takes the application far longer
  than the query takes the database, and its size, unlike the time, is the same on every machine.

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
      :ets.insert(@table, [{{:usage, test}, 0, 0, 0}, {{:test, self()}, test}])
      if !tags[:async], do: :ets.insert(@table, {:shared, test})
    end

    :ok
  end

  @doc """
  The number of a test's queries, the bytes of their SQL text together and those of the longest one,
  or `nil` for a test that uses no database.
  """
  @spec usage(module(), atom()) ::
          %{
            queries: non_neg_integer(),
            sql_bytes: non_neg_integer(),
            longest_sql_bytes: non_neg_integer()
          }
          | nil
  def usage(module, test) do
    case :ets.lookup(@table, {:usage, {module, test}}) do
      [{_key, queries, bytes, longest}] ->
        %{queries: queries, sql_bytes: bytes, longest_sql_bytes: longest}

      [] ->
        nil
    end
  end

  @doc false
  def handle_query(_event, _measurements, %{query: query}, _config) do
    test =
      Enum.find_value([self() | Process.get(:"$callers", [])], &lookup({:test, &1})) ||
        lookup(:shared)

    if test && !String.contains?(query, @lock_polls), do: add(test, byte_size(query))

    :ok
  end

  defp add(test, bytes) do
    key = {:usage, test}
    [_queries, _bytes, longest] = :ets.update_counter(@table, key, [{2, 1}, {3, bytes}, {4, 0}])

    # Two processes of one test may both have a longer one; the longest stays.
    if bytes > longest do
      :ets.select_replace(@table, [
        {{key, :"$1", :"$2", :"$3"}, [{:<, :"$3", bytes}], [{{{:const, key}, :"$1", :"$2", bytes}}]}
      ])
    end
  end

  defp lookup(key) do
    case :ets.lookup(@table, key) do
      [{^key, value}] -> value
      [] -> nil
    end
  end
end
