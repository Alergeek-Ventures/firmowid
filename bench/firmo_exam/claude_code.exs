defmodule FirmoExam.ClaudeCode do
  @moduledoc """
  Answers a question with a Claude model run by the Claude Code program, on the subscription the
  program is signed in to, in place of AshAi.ToolLoop and a paid API.

  Claude Code gets the assistant's instructions instead of its own, none of its built-in tools, and
  the assistant's tools from a local MCP server. Each call runs through AshAi.ToolLoop in the
  process of the attempt, which owns the database transaction, so approval, execution and replies are
  the same as with any other model. What differs: the tools' names carry the server's prefix, and
  Claude Code adds one or two thousand tokens of its own, such as the date.
  """

  @behaviour Plug

  alias ReqLLM.Message
  alias ReqLLM.ToolCall

  @server "firmowid"

  # The program's limits and defaults that would otherwise change what the model sees: descriptions
  # and results are never cut or moved to a file, all tools are listed at once, the conversation is
  # never summarized, and effort and thinking are left to the provider's defaults, as in the application.
  @environment %{
    "CLAUDE_CODE_DISABLE_AUTO_MEMORY" => "1",
    "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC" => "1",
    "CLAUDE_CODE_DISABLE_THINKING" => "1",
    "CLAUDE_CODE_EFFORT_LEVEL" => "auto",
    "CLAUDE_CODE_MAX_MCP_DESCRIPTION_LENGTH" => "100000",
    "CLAUDE_CODE_MCP_TOOL_IDLE_TIMEOUT" => "3600000",
    "DISABLE_AUTO_COMPACT" => "1",
    "ENABLE_TOOL_SEARCH" => "false",
    "MAX_MCP_OUTPUT_TOKENS" => "1000000",
    "MCP_TOOL_TIMEOUT" => "3600000"
  }

  # With one of these set the program would bill an API or cloud account instead of the subscription.
  @paid_access ~w(ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_FOUNDRY
                  CLAUDE_CODE_USE_VERTEX)

  # Far longer than one reply of a model takes; the wait starts anew with every message.
  @silence to_timeout(minute: 15)

  @doc "Takes the options of AshAi.ToolLoop.run/2 and returns the same kind of result."
  def run(model, question, instructions, loop_options) do
    {tools, _registry} =
      loop_options |> AshAi.Options.validate!() |> AshAi.Tools.build_tools_and_registry()

    {:ok, server} =
      Bandit.start_link(
        plug: {__MODULE__, {self(), tools}},
        ip: :loopback,
        port: 0,
        startup_log: false
      )

    {:ok, {_address, port}} = ThousandIsland.listener_info(server)
    directory = Path.join(System.tmp_dir!(), "firma-#{port}")
    File.mkdir_p!(directory)

    program =
      open(
        directory,
        arguments(model, question, instructions, port, loop_options[:max_iterations])
      )

    {:os_pid, os_pid} = Port.info(program, :os_pid)

    try do
      program
      |> follow(loop_options, "", [])
      |> result(model, Enum.map(tools, & &1.name))
    after
      # Does nothing after a normal end; otherwise the program would go on using the subscription.
      if Port.info(program), do: System.cmd("kill", [to_string(os_pid)])
      Supervisor.stop(server)
      File.rm_rf!(directory)
    end
  end

  defp arguments(model, question, instructions, port, max_turns) do
    servers = %{mcpServers: %{@server => %{type: "http", url: "http://127.0.0.1:#{port}"}}}

    [
      "--print",
      question,
      "--model",
      model,
      "--system-prompt",
      instructions,
      "--max-turns",
      to_string(max_turns),
      "--mcp-config",
      Jason.encode!(servers),
      "--strict-mcp-config",
      "--allowedTools",
      "mcp__#{@server}",
      "--disallowedTools",
      "EndConversation",
      "--tools",
      "",
      "--setting-sources",
      "",
      "--no-session-persistence",
      "--output-format",
      "stream-json",
      "--verbose"
    ]
  end

  # The shell only closes the standard input, which the program would otherwise wait for.
  defp open(directory, arguments) do
    unset = for name <- @paid_access, do: {to_charlist(name), false}
    set = for {name, value} <- @environment, do: {to_charlist(name), to_charlist(value)}
    claude = System.find_executable("claude") || raise "The claude program is not installed."

    Port.open({:spawn_executable, "/bin/sh"}, [
      :binary,
      :exit_status,
      cd: directory,
      env: unset ++ set,
      args: ["-c", ~s(exec "$0" "$@" < /dev/null), claude | arguments]
    ])
  end

  defp follow(port, loop_options, output, replies) do
    receive do
      {^port, {:data, data}} ->
        follow(port, loop_options, output <> data, replies)

      {^port, {:exit_status, _status}} ->
        {for(line <- String.split(output, "\n", trim: true), do: Jason.decode!(line)), Enum.reverse(replies)}

      {:call, from, reference, name, arguments} ->
        reply = call(name, arguments, length(replies), loop_options)
        send(from, {reference, reply})
        follow(port, loop_options, output, [reply | replies])
    after
      @silence -> {[], Enum.reverse(replies)}
    end
  end

  # A conversation that ends in an unanswered call makes the loop run that call before it asks the
  # model; the first tool message ends the loop there.
  defp call(name, arguments, number, loop_options) do
    call = ToolCall.new("call_#{number}", name, Jason.encode!(arguments))

    [%Message{role: :assistant, content: [], tool_calls: [call]}]
    |> AshAi.ToolLoop.stream(loop_options)
    |> Enum.find_value(fn
      {:message, %{role: :tool} = message} -> message
      _event -> nil
    end)
  end

  defp result({events, replies}, model, tools) do
    started = Enum.find(events, %{}, &(&1["type"] == "system" and &1["subtype"] == "init"))
    finished = Enum.find(events, %{}, &(&1["type"] == "result"))
    answers = for %{"type" => "assistant", "message" => message} <- events, do: message

    cond do
      started == %{} or finished == %{} ->
        {:error, "Claude Code gave no result."}

      Enum.sort(started["tools"]) != tools |> Enum.map(&"mcp__#{@server}__#{&1}") |> Enum.sort() ->
        {:error, "Other tools than the assistant's: #{inspect(started["tools"])}"}

      # The plan's limit among others: the program words it as a reply of its own.
      finished["is_error"] and finished["subtype"] != "error_max_turns" ->
        {:error, finished["result"] || finished["errors"]}

      Enum.uniq(Enum.map(answers, & &1["model"])) -- [model] != [] ->
        {:error, "Another model answered: #{inspect(Enum.map(answers, & &1["model"]))}"}

      finished["subtype"] == "error_max_turns" ->
        {:error, :max_iterations_reached}

      true ->
        {:ok,
         %{
           final_text: finished["result"],
           iterations: answers |> Enum.uniq_by(& &1["id"]) |> length(),
           messages: replies,
           usage: usage(finished)
         }}
    end
  end

  # The list price of the tokens, for comparison; a subscription is not billed by them.
  defp usage(%{"usage" => usage, "total_cost_usd" => usd}) do
    %{
      input_tokens:
        usage["input_tokens"] + usage["cache_read_input_tokens"] +
          usage["cache_creation_input_tokens"],
      cache_read_tokens: usage["cache_read_input_tokens"],
      cache_write_tokens: usage["cache_creation_input_tokens"],
      output_tokens: usage["output_tokens"],
      usd: usd
    }
  end

  @impl Plug
  def init(options), do: options

  @impl Plug
  def call(%{method: "POST"} = conn, {attempt, tools}) do
    {:ok, body, conn} = Plug.Conn.read_body(conn)

    case Jason.decode!(body) do
      %{"id" => id, "method" => method} = request ->
        reply =
          Map.merge(%{jsonrpc: "2.0", id: id}, answer(method, request["params"], attempt, tools))

        conn
        |> Plug.Conn.put_resp_content_type("application/json")
        |> Plug.Conn.send_resp(200, Jason.encode!(reply))

      _notification ->
        Plug.Conn.send_resp(conn, 202, "")
    end
  end

  # The server has no stream of its own to offer.
  def call(conn, _options), do: Plug.Conn.send_resp(conn, 405, "")

  defp answer("initialize", params, _attempt, _tools) do
    %{
      result: %{
        protocolVersion: params["protocolVersion"],
        capabilities: %{tools: %{}},
        serverInfo: %{name: @server, version: "1"}
      }
    }
  end

  defp answer("tools/list", _params, _attempt, tools) do
    listed =
      for tool <- tools do
        %{
          name: tool.name,
          description: tool.description,
          inputSchema: ReqLLM.Schema.to_json(tool.parameter_schema),
          _meta: %{"anthropic/maxResultSizeChars" => 500_000}
        }
      end

    %{result: %{tools: listed}}
  end

  defp answer("tools/call", %{"name" => name} = params, attempt, _tools) do
    reference = make_ref()
    send(attempt, {:call, self(), reference, name, params["arguments"] || %{}})

    receive do
      {^reference, message} ->
        %{result: %{content: for(part <- message.content, do: %{type: "text", text: part.text})}}
    end
  end

  # Claude Code first asks for a newer revision of the protocol and falls back on this error.
  defp answer(_method, _params, _attempt, _tools), do: %{error: %{code: -32_601, message: "Method not found"}}
end
