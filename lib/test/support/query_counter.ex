defmodule Firmowid.Test.Support.QueryCounter do
  @moduledoc """
  Counts the database queries each test issues, as a measure of the work a page does.

  Off unless the environment variable `QUERY_COUNTS_FILE` names a file. Then every test that sets up the
  sandbox appends one JSON line to that file when it ends: how many queries it issued, from where,
  and the statements its pages repeated most.

  A query belongs to the test whose process issued it, or whose process is among the `$callers` of
  the process that did: a LiveView and the tasks it starts. A query from any other process goes to
  the test that shares its connection (`async: false`), if one runs. The kinds are:

    * `test` - the test process outside a request: fixtures and direct calls
    * `request` - the test process while the endpoint handles a request
    * `spawned` - a LiveView or a task of the test
    * `shared` - an unrelated process during a test that shares its connection
  """

  @table __MODULE__
  @kinds [:test, :request, :spawned, :shared]
  @request_events [
    [:phoenix, :endpoint, :start],
    [:phoenix, :endpoint, :stop],
    [:phoenix, :router_dispatch, :exception]
  ]

  @doc "Starts counting when `QUERY_COUNTS_FILE` is set. Called once from the test helper."
  @spec start() :: :ok
  def start do
    case System.get_env("QUERY_COUNTS_FILE") do
      path when path in [nil, ""] ->
        :ok

      path ->
        start_table()
        :persistent_term.put(@table, path)
        query_event = Firmowid.Repo.config()[:telemetry_prefix] ++ [:query]
        :ok = :telemetry.attach(@table, query_event, &__MODULE__.handle_query/4, nil)
        :ok = :telemetry.attach_many({@table, :request}, @request_events, &__MODULE__.handle_request/4, nil)
        ExUnit.after_suite(fn _result -> finish(query_event) end)
        :ok
    end
  end

  @doc "Counts the queries of the calling test until it ends. Called from the sandbox setup."
  @spec track(map()) :: :ok
  def track(tags) do
    if :persistent_term.get(@table, nil) do
      test = self()
      :ets.insert(@table, {{:tracked, test}, true})
      if !tags[:async], do: :ets.insert(@table, {:shared, test})
      ExUnit.Callbacks.on_exit({@table, test}, fn -> flush(test, tags) end)
    end

    :ok
  end

  @doc false
  @spec handle_query([atom()], map(), map(), term()) :: :ok
  def handle_query(_event, measurements, metadata, _config) do
    case attribute(self()) do
      nil ->
        add({:count, :none, :unattributed}, 1)

      {test, kind} ->
        add({:count, test, kind}, 1)
        add({:time, test}, Map.get(measurements, :total_time, 0))
        # Statements are kept for the page's work only: fixtures and helpers that poll would bury it.
        if kind in [:request, :spawned], do: add_statement(test, to_string(metadata[:query]))
    end

    :ok
  end

  defp add_statement(test, sql) do
    hash = :erlang.phash2(sql)
    :ets.insert_new(@table, {{:sql, hash}, sql})
    add({:statement, test, hash}, 1)
  end

  @doc false
  @spec handle_request([atom()], map(), map(), term()) :: :ok
  def handle_request([:phoenix, :endpoint, :start], _measurements, _metadata, _config) do
    :ets.insert(@table, {{:in_request, self()}, true})
    :ok
  end

  def handle_request(_event, _measurements, _metadata, _config) do
    :ets.delete(@table, {:in_request, self()})
    :ok
  end

  # The table lives in a process of its own: the one that evaluates the test helper may end before
  # the tests do.
  defp start_table do
    caller = self()

    spawn(fn ->
      :ets.new(@table, [:named_table, :public, :ordered_set, write_concurrency: true])
      send(caller, {@table, :ready})
      Process.sleep(:infinity)
    end)

    receive do
      {@table, :ready} -> :ok
    end
  end

  defp attribute(pid) do
    cond do
      tracked?(pid) ->
        {pid, if(:ets.member(@table, {:in_request, pid}), do: :request, else: :test)}

      caller = Enum.find(Process.get(:"$callers", []), &tracked?/1) ->
        {caller, :spawned}

      true ->
        case :ets.lookup(@table, :shared) do
          [{:shared, test}] -> {test, :shared}
          [] -> nil
        end
    end
  end

  defp tracked?(pid), do: :ets.member(@table, {:tracked, pid})

  defp add(key, amount), do: :ets.update_counter(@table, key, {2, amount}, {key, 0})

  defp take(key) do
    case :ets.take(@table, key) do
      [{^key, value}] -> value
      [] -> 0
    end
  end

  # Runs in ExUnit's exit process, after the test process is gone.
  defp flush(test, tags) do
    if :ets.take(@table, {:tracked, test}) != [] do
      :ets.match_delete(@table, {:shared, test})
      :ets.delete(@table, {:in_request, test})
      counts = Map.new(@kinds, &{&1, take({:count, test, &1})})
      statements = :ets.select(@table, [{{{:statement, test, :"$1"}, :"$2"}, [], [{{:"$1", :"$2"}}]}])
      :ets.select_delete(@table, [{{{:statement, test, :_}, :_}, [], [true]}])

      line =
        Map.merge(counts, %{
          module: inspect(tags[:module]),
          name: to_string(tags[:test]),
          file: tags[:file] && Path.relative_to_cwd(tags[:file]),
          line: tags[:line],
          async: tags[:async] == true,
          total: counts |> Map.values() |> Enum.sum(),
          distinct: length(statements),
          db_us: System.convert_time_unit(take({:time, test}), :native, :microsecond),
          top: statements |> Enum.sort_by(&elem(&1, 1), :desc) |> Enum.take(5) |> Enum.map(&statement/1)
        })

      write(line)
    end

    :ok
  end

  defp statement({hash, count}) do
    [{_key, sql}] = :ets.lookup(@table, {:sql, hash})
    [count, shorten(sql)]
  end

  # Ash's SELECT lists are long: keep the start of the statement and what follows its first FROM.
  defp shorten(sql) do
    case String.split(sql, " FROM ", parts: 2) do
      [columns, rest] when byte_size(columns) > 160 ->
        String.slice(columns, 0, 120) <> " ... FROM " <> String.slice(rest, 0, 400)

      _other ->
        String.slice(sql, 0, 520)
    end
  end

  defp finish(query_event) do
    attached? = Enum.any?(:telemetry.list_handlers(query_event), &(&1.id == @table))
    write(%{summary: true, unattributed: take({:count, :none, :unattributed}), attached: attached?})
  end

  # One write call per line on a file opened for appending, so lines of concurrent tests do not mix.
  defp write(line) do
    File.write!(:persistent_term.get(@table), [Jason.encode_to_iodata!(line), ?\n], [:append])
  end
end
