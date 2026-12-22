defmodule Firmowid.Assistant.Script do
  @moduledoc """
  Runs one JavaScript program of the in-app assistant in a process of its own (`native/script`).

  The program reaches only the operations it is given, through the function passed to `run/3`: no
  network, files, environment or other JavaScript engine. Its time, steps, memory and output are
  bounded. Closing the port ends the process whatever the program is doing, which a NIF could not
  promise: the engine cannot interrupt a regular expression that backtracks forever.
  """

  @typedoc "Answers one operation call with the value the script gets or the error it can catch."
  @type answer :: (operation :: String.t(), arguments :: term() ->
                     {:ok, term()} | {:error, String.t()})

  # How long the program may compute between two operation calls.
  @compute_ms 10_000
  @max_calls 200

  @limits %{
    timeout_ms: 60_000,
    steps: 50_000_000,
    heap_bytes: 128 * 1024 * 1024,
    process_bytes: 1024 * 1024 * 1024,
    result_bytes: 32_000,
    log_bytes: 8_000
  }

  @doc """
  Runs the program and returns what it returned and logged, or its error with the line it is on.
  The answers are given one at a time in the calling process.
  """
  @spec run(String.t(), [String.t()], answer()) :: {:ok, map()} | {:error, map()}
  def run(source, operations, answer) do
    port =
      Port.open({:spawn_executable, executable()}, [
        :binary,
        :exit_status,
        packet: 4,
        env: Enum.map(System.get_env(), fn {name, _value} -> {to_charlist(name), false} end)
      ])

    try do
      send_message(port, %{source: source, operations: operations, limits: @limits})
      await(port, answer, 0)
    after
      close(port)
    end
  end

  defp await(port, answer, calls) do
    receive do
      {^port, {:data, data}} ->
        case Jason.decode!(data) do
          %{"call" => _call} when calls == @max_calls ->
            {:error,
             failure("The script made more than #{@max_calls} operation calls. Read lists instead of single records.")}

          %{"call" => call, "operation" => operation, "arguments" => arguments} ->
            send_message(port, reply(call, answer.(operation, arguments)))
            await(port, answer, calls + 1)

          %{"error" => _error} = outcome ->
            {:error, outcome}

          outcome ->
            {:ok, outcome}
        end

      # The process limit ends the program without an outcome when a built-in takes too much memory.
      {^port, {:exit_status, _status}} ->
        {:error, failure("The script used too much memory.")}
    after
      @compute_ms -> {:error, failure("The script computed for too long.")}
    end
  end

  defp reply(call, {:ok, value}), do: %{call: call, ok: value}
  defp reply(call, {:error, message}), do: %{call: call, error: message}

  defp failure(message), do: %{"error" => %{"message" => message}, "logs" => []}

  # The program may have ended already, which closes the port from its side.
  defp send_message(port, message) do
    Port.command(port, Jason.encode_to_iodata!(message))
  rescue
    ArgumentError -> false
  end

  defp close(port) do
    if Port.info(port), do: Port.close(port)
    flush(port)
  rescue
    ArgumentError -> flush(port)
  end

  defp flush(port) do
    receive do
      {^port, _message} -> flush(port)
      {:EXIT, ^port, _reason} -> flush(port)
    after
      0 -> :ok
    end
  end

  defp executable, do: Application.app_dir(:firmowid, "priv/native/firmowid-script")
end
