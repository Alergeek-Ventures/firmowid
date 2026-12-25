defmodule FirmoExam.Attempt do
  @moduledoc """
  One attempt at one task: the assistant's own instructions, tools and approval policy, run by one
  model inside a database transaction that is always rolled back.

  It repeats Firmowid.Assistant.Actions.Respond with four differences: every change the assistant
  proposes is approved at once, the model has no fallback, there are no notes from earlier
  conversations, and the public company registers are unavailable.
  """

  alias Ecto.Adapters.SQL.Sandbox
  alias FirmoExam.Changes
  alias FirmoExam.ClaudeCode
  alias FirmoExam.Company
  alias FirmoExam.Tasks
  alias Firmowid.Assistant.CodeMode
  alias Firmowid.Assistant.InvoiceCard
  alias Firmowid.Assistant.Prompt
  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.LLM
  alias Firmowid.Repo
  alias ReqLLM.Message.ContentPart

  # Covers a wait for another attempt's records, up to the query timeout in run.exs, and its own work.
  @timeout to_timeout(hour: 1)

  @doc "Runs the task and returns the graded record of the attempt."
  def run(task, model, number) do
    started = System.monotonic_time(:millisecond)

    {reply, changes} =
      in_rolled_back_company(fn scope ->
        before = Changes.snapshot()
        reply = ask(scope, model, Tasks.message(task))
        {reply, Changes.between(before, Changes.snapshot())}
      end)

    task
    |> grade(changes, reply[:text])
    |> Map.merge(reply)
    # An attempt that ran out of calls fails even when its changes were already right.
    |> Map.update!(:passed, &(&1 and is_nil(reply.error)))
    |> Map.merge(%{
      task: task.key,
      model: model,
      attempt: number,
      changes: Enum.map(changes, &inspect(&1, limit: :infinity)),
      seconds: div(System.monotonic_time(:millisecond) - started, 1000)
    })
  end

  @doc "Runs the function on the company in a transaction that never commits."
  def in_rolled_back_company(function) do
    :ok = Sandbox.checkout(Repo, ownership_timeout: @timeout)

    try do
      {:ok, scope} = ToolPolicy.fresh_scope(Company.identity())
      function.(scope)
    after
      Sandbox.checkin(Repo)
    end
  end

  @doc "Whether the answer and the changes are both exactly what the task expects."
  def grade(task, changes, text) do
    answer = answer(text)
    answer_right? = is_nil(task.answer) or right?(task.answer, answer)
    changes_right? = changes == Enum.sort(task.changes)

    %{
      passed: answer_right? and changes_right?,
      answer: answer,
      answer_right: answer_right?,
      changes_right: changes_right?
    }
  end

  # The last answer line, without Markdown emphasis.
  defp answer(nil), do: nil

  defp answer(text) do
    case Regex.scan(~r/WYNIK:\s*(.+)/u, String.replace(text, ["*", "`"], "")) do
      [] -> nil
      matches -> matches |> List.last() |> List.last() |> String.trim()
    end
  end

  defp right?(_expected, nil), do: false

  # A remark after the word is fine; the expected words are never the beginning of one another.
  defp right?({:text, expected}, answer),
    do: answer |> String.upcase() |> String.replace(~r/^[^\p{L}\p{N}]+/u, "") |> String.starts_with?(expected)

  defp right?({:date, expected}, answer), do: Regex.run(~r/\d{4}-\d\d-\d\d/, answer) == [Date.to_iso8601(expected)]

  defp right?({:amount, expected}, answer), do: amount?(answer, expected)

  defp right?({:amount_and_date, amount, date}, answer), do: amount?(answer, amount) and right?({:date, date}, answer)

  # The first figure on the line, with or without spaces, dots or commas between the thousands.
  @amount ~r/[-−]?(?:\d{1,3}(?:[ \x{a0}\x{202f}.,]\d{3})+(?!\d)|\d+)(?:[.,]\d{1,2})?/u

  defp amount?(answer, expected) do
    case Regex.run(@amount, answer) do
      [figure] -> figure |> plain() |> Decimal.new() |> Decimal.equal?(Decimal.new(expected))
      nil -> false
    end
  end

  # Only a separator followed by one or two last digits is a decimal one.
  defp plain(figure) do
    figure
    |> String.replace("−", "-")
    |> String.replace(~r/[.,](?=\d{1,2}$)/, "_")
    |> String.replace(~r/[^\d_-]/u, "")
    |> String.replace("_", ".")
  end

  defp ask(scope, model, question) do
    tools = ToolPolicy.tools(scope)
    {:ok, log} = Agent.start_link(fn -> [] end)

    options =
      [
        otp_app: :firmowid,
        tools: Enum.map(tools, & &1.name),
        extra_tools: [InvoiceCard.tool(scope) | CodeMode.tools(scope, %{})],
        actor: scope.actor,
        tenant: scope.tenant,
        context: %{},
        approve_tool_call: fn call, _context ->
          decision = approve(call, tools)

          Agent.update(
            log,
            &[
              %{
                id: call.id,
                name: call.name,
                arguments: call.arguments,
                decision: inspect(decision)
              }
              | &1
            ]
          )

          if decision == :ask, do: :ok, else: decision
        end,
        on_tool_start: fn _event -> ToolPolicy.ensure_current!(scope) end,
        max_iterations: 20
      ]

    result = converse(model, question, Prompt.system(scope.actor), options)

    calls = log |> Agent.get(& &1) |> Enum.reverse()
    Agent.stop(log)

    case result do
      {:ok, run} ->
        %{
          text: run.final_text,
          model_calls: run.iterations,
          tools: with_results(calls, run.messages),
          usage: usage(run.usage),
          error: nil
        }

      {:error, reason} ->
        %{text: nil, model_calls: nil, tools: calls, usage: %{}, error: inspect(reason)}
    end
  end

  defp converse("claude-code:" <> model, question, instructions, options) do
    options = Keyword.put(options, :model, "anthropic:" <> model)
    ClaudeCode.run(model, question, instructions, options)
  end

  defp converse(model, question, instructions, options) do
    AshAi.ToolLoop.run(
      [ReqLLM.Context.user(question)],
      [
        model: "openrouter:" <> model,
        system_prompt: fn _opts ->
          [ContentPart.text(instructions, %{cache_control: %{type: "ephemeral"}})]
        end,
        req_llm_opts: request_options()
      ] ++ options
    )
  end

  # The beginning of each tool's reply, to explain a wrong answer without running it again.
  defp with_results(calls, messages) do
    replies =
      for %{role: :tool} = message <- messages,
          into: %{},
          do: {message.tool_call_id, message.content}

    for call <- calls do
      Map.put(
        call,
        :result,
        replies[call.id] |> List.wrap() |> Enum.map_join(& &1.text) |> String.slice(0, 1500)
      )
    end
  end

  # The key runs on the company's own provider accounts, where OpenRouter reports a cost of zero, so
  # the cost comes from the tokens and list prices, as ReqLLM works it out.
  defp usage(usage) do
    usage
    |> Map.take([:input_tokens, :cache_read_tokens, :cache_write_tokens, :output_tokens, :usd])
    |> Map.put_new(:usd, Map.get(usage, :input_cost, 0) + Map.get(usage, :output_cost, 0))
  end

  # It asks the public registers, which know nothing of an invented company and count each request.
  defp approve(%{name: "look_up_company"}, _tools), do: {:deny, "The registers are unavailable."}

  defp approve(call, tools) do
    if call.name in [InvoiceCard.name() | CodeMode.names()],
      do: :ok,
      else: ToolPolicy.approve(call, tools)
  end

  # The assistant's routing without its fallback models: the exam must know who answered.
  defp request_options do
    options = LLM.request_options(:assistant)
    update_in(options[:provider_options], &Keyword.delete(&1, :openrouter_models))
  end
end
