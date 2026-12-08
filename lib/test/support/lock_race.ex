defmodule Firmowid.Test.Support.LockRace do
  @moduledoc """
  Runs both sides of a lock-order race on separate database connections.

  The test's sandbox transaction is rolled back, so a side another connection must
  see runs unboxed. One side pauses right after the statement that took its locks
  (`paused/2`), the other then blocks on them (`blocked/1`), and `resume/1` lets
  the paused side finish. Ecto emits the query event once the statement has run, so
  the paused side already holds every lock it took.
  """

  import ExUnit.Assertions
  import ExUnit.CaptureLog

  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.Repo

  @timeout 10_000

  @doc """
  Pauses the query containing every fragment this side set, after it executed.
  """
  @spec pause(atom() | [atom()], map(), map(), pid()) :: :ok
  def pause(_event, _measurements, %{query: query}, parent) do
    with fragments when is_list(fragments) <- Process.get(:pause_after_query),
         true <- Enum.all?(fragments, &String.contains?(query, &1)) do
      Process.delete(:pause_after_query)
      send(parent, {:paused, self()})

      receive do
        :resume -> :ok
      after
        @timeout -> raise "query pause timed out"
      end
    end

    :ok
  end

  @doc """
  Runs `fun` on its own connection until the first query containing every fragment,
  and returns once it is paused there.
  """
  @spec paused([String.t()], (-> result)) :: {Task.t(), pid()} when result: term()
  def paused(fragments, fun) do
    handler = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(handler, [:firmowid, :repo, :query], &__MODULE__.pause/4, self())
    ExUnit.Callbacks.on_exit(fn -> :telemetry.detach(handler) end)

    task =
      Task.async(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          Process.put(:pause_after_query, fragments)
          outcome(fun)
        end)
      end)

    assert_receive {:paused, pid}, @timeout
    {task, pid}
  end

  @doc "Lets the paused side finish and returns its result."
  @spec resume({Task.t(), pid()}) :: term()
  def resume({task, pid}) do
    send(pid, :resume)
    Task.await(task, @timeout)
  end

  @doc """
  Starts `fun` on its own connection and returns once it waits for a lock the
  paused side holds.
  """
  @spec blocked((-> result)) :: Task.t() when result: term()
  def blocked(fun) do
    parent = self()

    task =
      Task.async(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          %{rows: [[backend_pid]]} = Repo.query!("SELECT pg_backend_pid()")
          send(parent, {:backend, backend_pid})
          fun.()
        end)
      end)

    assert_receive {:backend, backend_pid}, @timeout
    await_lock(task, backend_pid, System.monotonic_time(:millisecond) + @timeout)
    task
  end

  @doc "Runs `fun` on its own connection and returns its result."
  @spec independently((-> result)) :: result when result: term()
  def independently(fun), do: Task.await(Task.async(fn -> Sandbox.unboxed_run(Repo, fun) end), @timeout)

  # A raised error is returned, so a failed race reports the database error.
  defp outcome(fun) do
    {result, _log} = with_log(fn -> {:ok, fun.()} end)
    result
  rescue
    error -> {:error, error}
  end

  # Polls until the connection waits on a lock, up to a deadline in time rather than
  # a number of queries, so a slow database does not fail the test.
  defp await_lock(task, backend_pid, deadline) do
    if result = Task.yield(task, 0),
      do: flunk("the second side escaped the lock: #{inspect(result)}")

    %{rows: [[blocked]]} =
      Repo.query!("SELECT cardinality(pg_blocking_pids($1)) > 0", [backend_pid])

    cond do
      blocked ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("the second side did not reach its lock")

      true ->
        await_lock(task, backend_pid, deadline)
    end
  end
end
