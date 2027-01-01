defmodule Firmowid.TestReport do
  @moduledoc """
  ExUnit formatter that writes one JSON line per test to the file named by `TEST_REPORT`.

  `scripts/ci-test.sh` reads the report to decide whether a failed run earns a second try and to
  record the tests that needed one. The report also lists how long every test took, how many
  database queries it issued and how long their SQL text was: `scripts/ci-test.sh` fails when one
  query is too long, and `scripts/ci-query-report.sh` compares the queries with main's.

  A failure's `cause` is a deadline that an overloaded machine can miss, or `other`. Messages stay
  out of the report, as they can quote test data.
  """

  use GenServer

  alias Firmowid.TestQueries

  @impl true
  # sobelow_skip ["Traversal.FileModule"]
  # TEST_REPORT is set by scripts/ci-test.sh or by whoever starts the tests. The formatter runs
  # only inside `mix test`, never on input from the web.
  def init(opts) do
    file = File.open!(System.fetch_env!("TEST_REPORT"), [:write, :utf8])
    :ok = TestQueries.start()

    write(file, %{
      type: "start",
      seed: opts[:seed],
      max_cases: opts[:max_cases],
      schedulers: System.schedulers_online()
    })

    {:ok, %{file: file, unfinished_modules: 0}}
  end

  @impl true
  def handle_cast({:module_started, _module}, state) do
    {:noreply, Map.update!(state, :unfinished_modules, &(&1 + 1))}
  end

  # A failed setup_all, or an on_exit registered in one. ExUnit may count no test as failed.
  def handle_cast({:module_finished, module}, state) do
    if match?({:failed, _failures}, module.state) do
      write(state.file, %{type: "failed_module", module: inspect(module.name)})
    end

    {:noreply, Map.update!(state, :unfinished_modules, &(&1 - 1))}
  end

  def handle_cast({:test_finished, test}, state) do
    usage = TestQueries.usage(test.module, test.name)

    write(state.file, %{
      type: "test",
      module: inspect(test.module),
      test: Atom.to_string(test.name),
      file: Path.relative_to_cwd(test.tags.file),
      line: test.tags.line,
      ms: div(test.time, 1000),
      queries: usage && usage.queries,
      sql_bytes: usage && usage.sql_bytes,
      longest_sql_bytes: usage && usage.longest_sql_bytes,
      result: result(test.state),
      cause: cause(test.state)
    })

    {:noreply, state}
  end

  # Only a run that got this far, with no module lost on the way, is a complete run.
  def handle_cast({:suite_finished, _times}, state) do
    TestQueries.stop()
    write(state.file, %{type: "end", unfinished_modules: state.unfinished_modules})
    {:noreply, state}
  end

  def handle_cast(_event, state), do: {:noreply, state}

  defp result(nil), do: "passed"
  defp result({state, _details}), do: Atom.to_string(state)

  defp cause({:failed, failures}) do
    case failures |> Enum.map(&failure_cause/1) |> Enum.uniq() do
      [cause] -> cause
      _several -> "other"
    end
  end

  defp cause(_state), do: nil

  defp failure_cause({:error, %ExUnit.AssertionError{}, _stack}), do: "other"
  defp failure_cause({:error, %ExUnit.TimeoutError{}, _stack}), do: "test_timeout"

  defp failure_cause({kind, reason, stack}) do
    message = Exception.format_banner(kind, reason, stack)

    cond do
      message =~ "DBConnection.ConnectionError" and message =~ "connection not available" ->
        "database_pool"

      # Postgrex cancels a query that misses its deadline. The test then reads the server's answer to
      # that, or the closed connection, whichever comes first.
      message =~
          ~r/57014 \(query_canceled\) canceling statement due to user request|DBConnection\.ConnectionError.*connection was closed by the pool/s ->
        "query_timeout"

      message =~ "expected async processes to finish within" ->
        "render_async"

      message =~ "exited in: GenServer.call" and message =~ "(EXIT) time out" ->
        "call_timeout"

      true ->
        "other"
    end
  end

  defp write(file, row), do: IO.write(file, [JSON.encode!(row), "\n"])
end
