defmodule Firmowid.Delegations.BoundedCommandTest do
  @moduledoc false
  # Not async: the timing bounds below measure process start-up, which a runner busy with
  # the async suite slowed past them.
  use ExUnit.Case, async: false

  alias Firmowid.Delegations.BoundedCommand

  # Well before any later stop (the 30 s deadline of the output test, the BEAM's fallback
  # 5 s after the deadline), so passing still proves which mechanism stopped the command.
  @stopped_in_ms 5_000

  test "returns the output and exit status of a successful command" do
    assert {:ok, "hello", 0} = BoundedCommand.run("sh", ["-c", "printf hello"], 5_000, 1_000)
  end

  test "stops a command whose output exceeds the limit" do
    pid_path =
      Path.join(System.tmp_dir!(), "bounded-command-#{System.unique_integer([:positive])}")

    on_exit(fn -> File.rm(pid_path) end)

    {elapsed_us, result} =
      :timer.tc(fn ->
        BoundedCommand.run(
          "sh",
          ["-c", "echo $$ > '#{pid_path}'; exec yes"],
          30_000,
          1_000
        )
      end)

    assert result == {:error, :output_limit}
    assert div(elapsed_us, 1_000) < @stopped_in_ms
    assert pid_path |> File.read!() |> String.trim() |> await_dead?()
  end

  test "reaps a command that falls silent after exceeding the output limit" do
    pid_path =
      Path.join(System.tmp_dir!(), "bounded-command-#{System.unique_integer([:positive])}")

    on_exit(fn -> File.rm(pid_path) end)

    result =
      BoundedCommand.run(
        "sh",
        ["-c", "echo $$ > '#{pid_path}'; head -c 1001 /dev/zero; exec sleep 30"],
        100,
        1_000
      )

    assert result == {:error, :output_limit}
    assert pid_path |> File.read!() |> String.trim() |> await_dead?()
  end

  test "does not limit other files written by the command" do
    file_path =
      Path.join(System.tmp_dir!(), "bounded-command-#{System.unique_integer([:positive])}")

    on_exit(fn -> File.rm(file_path) end)

    command = "dd if=/dev/zero of='#{file_path}' bs=2048 count=1 2>/dev/null; printf ok"
    assert {:ok, "ok", 0} = BoundedCommand.run("sh", ["-c", command], 5_000, 10)
    assert File.stat!(file_path).size == 2048
  end

  test "kills the operating-system process of a command that outlives the deadline" do
    pid_path =
      Path.join(System.tmp_dir!(), "bounded-command-#{System.unique_integer([:positive])}")

    on_exit(fn -> File.rm(pid_path) end)

    {elapsed_us, result} =
      :timer.tc(fn ->
        BoundedCommand.run(
          "sh",
          ["-c", "echo $$ > '#{pid_path}'; head -c 1000 /dev/zero; exec sleep 30"],
          100,
          1_000
        )
      end)

    assert result == {:error, :timeout}
    assert div(elapsed_us, 1_000) < @stopped_in_ms
    assert pid_path |> File.read!() |> String.trim() |> await_dead?()
  end

  defp await_dead?(pid, attempts \\ 20) do
    case File.read("/proc/#{pid}/stat") do
      {:ok, stat} when attempts > 0 ->
        if Regex.match?(~r/\) Z /, stat) do
          true
        else
          Process.sleep(50)
          await_dead?(pid, attempts - 1)
        end

      {:ok, _stat} ->
        false

      {:error, :enoent} ->
        true
    end
  end
end
