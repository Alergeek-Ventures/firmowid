defmodule Firmowid.Delegations.BoundedCommand do
  @moduledoc """
  Runs a local OS command under a wall-clock deadline and an output byte limit.

  The command redirects stdout and stderr through `head`, so excess output
  cannot accumulate in BEAM message queues or memory. Only enough output to
  detect crossing the limit is returned. A single `timeout` and a signal handler
  kill the operating-system processes before the result is returned.
  """

  @type result :: {:ok, binary(), non_neg_integer()} | {:error, :timeout | :output_limit}

  @kill_grace_ms 5_000

  # head is the only writer to the BEAM port and emits at most limit + 1 bytes.
  # Both long-running children are in the background: the shell's wait can be
  # interrupted by timeout, whose handler kills and reaps both before reporting 137.
  @runner """
  stop_jobs() {
    kill -KILL %1 %2 2>/dev/null
    wait %1 %2 2>/dev/null
  }
  terminate() {
    trap - HUP INT TERM
    stop_jobs
    exit 137
  }
  trap terminate HUP INT TERM
  trap stop_jobs EXIT
  directory=$1
  output_limit=$2
  shift 2
  mkfifo "$directory/output" || exit 125
  "$@" >"$directory/output" 2>&1 &
  command_pid=$!
  head -c "$output_limit" "$directory/output" &
  head_pid=$!
  wait "$head_pid"
  head_status=$?
  if test "$head_status" -ne 0; then
    stop_jobs
    exit 125
  fi
  wait "$command_pid"
  status=$?
  exit "$status"
  """

  @doc "Runs `command` with `args`, bounding its runtime and captured output size."
  @spec run(String.t(), [String.t()], pos_integer(), non_neg_integer()) :: result()
  # sobelow_skip ["CI.System"]
  # Both binaries are local executables resolved with System.find_executable/1;
  # command arguments are passed separately rather than interpolated into the script.
  def run(command, args, timeout_ms, max_output_bytes) do
    command = ensure_executable!(command)
    timeout = ensure_executable!("timeout")
    parent = self()
    ref = make_ref()
    seconds = :erlang.float_to_binary(timeout_ms / 1000, decimals: 3)
    output_limit = Integer.to_string(max_output_bytes + 1)
    directory = temporary_directory!()

    try do
      {pid, monitor} =
        spawn_monitor(fn ->
          try do
            try do
              {output, status} =
                System.cmd(
                  timeout,
                  [
                    "-s",
                    "TERM",
                    seconds,
                    "sh",
                    "-c",
                    @runner,
                    "sh",
                    directory,
                    output_limit,
                    command | args
                  ],
                  into: ""
                )

              send(parent, {ref, result(status, output, max_output_bytes)})
            rescue
              error ->
                send(parent, {ref, {:raise, error, __STACKTRACE__}})
            end
          after
            File.rm_rf!(directory)
          end
        end)

      receive do
        {^ref, {:raise, error, stacktrace}} ->
          Process.demonitor(monitor, [:flush])
          :erlang.raise(:error, error, stacktrace)

        {^ref, result} ->
          Process.demonitor(monitor, [:flush])
          result

        {:DOWN, ^monitor, :process, ^pid, :normal} ->
          raise "bounded command runner exited without a result"

        {:DOWN, ^monitor, :process, ^pid, reason} ->
          exit(reason)
      after
        timeout_ms + @kill_grace_ms ->
          Process.exit(pid, :kill)
          await_exit(ref, monitor, pid)
          {:error, :timeout}
      end
    after
      File.rm_rf!(directory)
    end
  end

  defp result(status, output, max_output_bytes) do
    cond do
      byte_size(output) > max_output_bytes ->
        {:error, :output_limit}

      status in [124, 137, 143] ->
        {:error, :timeout}

      status in [1, 125, 126, 127] ->
        raise "bounded command could not be executed (status #{status})"

      true ->
        {:ok, output, status}
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  # The path uses a locally generated random name under the configured temporary directory,
  # never user-controlled input.
  defp temporary_directory! do
    random = Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)
    path = Path.join(System.tmp_dir!(), "firmowid-command-#{random}")
    File.mkdir!(path)
    File.chmod!(path, 0o700)
    path
  end

  defp ensure_executable!(command) do
    System.find_executable(command) || :erlang.error(:enoent, [command])
  end

  defp await_exit(ref, monitor, pid) do
    receive do
      {^ref, _result} -> await_exit(ref, monitor, pid)
      {:DOWN, ^monitor, :process, ^pid, _reason} -> :ok
    end
  end
end
