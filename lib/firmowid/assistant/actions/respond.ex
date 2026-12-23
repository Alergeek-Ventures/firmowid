defmodule Firmowid.Assistant.Actions.Respond do
  @moduledoc "Streams one assistant turn for the conversation selected by AshOban."
  use Ash.Resource.ManualUpdate

  alias AshAi.Transcript, as: AshTranscript
  alias Firmowid.Assistant
  alias Firmowid.Assistant.CodeMode
  alias Firmowid.Assistant.Conversation
  alias Firmowid.Assistant.InvoiceCard
  alias Firmowid.Assistant.Prompt
  alias Firmowid.Assistant.Telemetry
  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.Assistant.Transcript
  alias Firmowid.Core
  alias Firmowid.LLM
  alias ReqLLM.Message.ContentPart

  @doc "Runs the selected turn and returns its terminal conversation or the stream error."
  @spec update(Ash.Changeset.t(), Keyword.t(), Ash.Resource.ManualUpdate.Context.t()) ::
          {:ok, Ash.Resource.Record.t()} | {:error, term()}
  @impl true
  def update(changeset, _opts, context) do
    conversation = changeset.data
    opts = [actor: context.actor, tenant: context.tenant, context: context.source_context]

    case ToolPolicy.fresh_scope(conversation) do
      {:ok, scope} ->
        scope =
          if impersonated?(changeset),
            do: %{scope | actor: Core.mark_impersonated(scope.actor)},
            else: scope

        stream(conversation, scope, opts, tool_context(changeset))

      {:error, :actor_tenant_mismatch} ->
        {:ok, Conversation.fail!(conversation, %{reason: "access_revoked"}, opts)}
    end
  end

  defp stream(conversation, scope, opts, tool_context) do
    tools = ToolPolicy.tools(scope)
    {model, llm_opts} = LLM.assistant_choice(scope)

    messages =
      Assistant.list_messages!(
        %{conversation_id: conversation.id},
        Keyword.put(opts, :page, false)
      )

    result =
      conversation
      |> Map.put(:messages, messages)
      |> Transcript.messages()
      |> AshAi.ToolLoop.stream(
        otp_app: :firmowid,
        model: model,
        tools: Enum.map(tools, & &1.name),
        extra_tools: [InvoiceCard.tool(scope) | CodeMode.tools(scope, tool_context)],
        actor: scope.actor,
        tenant: scope.tenant,
        # Only the analytics source, never the worker's private AshOban authorization context.
        context: tool_context,
        system_prompt: fn _opts -> system_prompt(scope.actor) end,
        approve_tool_call: fn call, _context -> approve(call, tools) end,
        on_tool_start: fn _event -> ToolPolicy.ensure_current!(scope) end,
        approvals: ToolPolicy.approvals(conversation.approvals),
        req_llm_opts: Telemetry.request_options(conversation, scope) ++ llm_opts,
        max_iterations: 20
      )
      |> Enum.reduce_while(
        %{conversation: conversation, result_status: nil},
        &handle_stream_event(&1, &2, opts)
      )

    case result do
      {:error, _reason} = error -> error
      state -> finish(state, opts)
    end
  end

  # Scripts only read, whatever they call, and a card only shows an invoice.
  defp approve(call, tools) do
    if call.name in [InvoiceCard.name() | CodeMode.names()],
      do: :ok,
      else: ToolPolicy.approve(call, tools)
  end

  # Every iteration of a turn sends the same tools and instructions first. Marking the end of the
  # instructions lets Anthropic's models read that prefix from their cache, for a fraction of
  # the price, on every iteration after the first; other providers ignore the mark.
  defp system_prompt(actor) do
    [ContentPart.text(Prompt.system(actor), %{cache_control: %{type: "ephemeral"}})]
  end

  # A superuser's session as the user reports nothing for that user, and the actor is loaded
  # without token claims, so the queued job says whether it was started under impersonation.
  defp tool_context(changeset) do
    if impersonated?(changeset), do: %{}, else: %{analytics_source: :assistant}
  end

  defp impersonated?(changeset) do
    case changeset.context do
      %{ash_oban: %{job: %Oban.Job{args: args}}} ->
        args |> Map.get("metadata", %{}) |> Map.get("impersonated?", false)

      _ ->
        false
    end
  end

  defp handle_stream_event({:content, text}, state, _opts) when is_binary(text) do
    id = state.conversation.id
    Phoenix.PubSub.broadcast(Firmowid.PubSub, Assistant.topic(id), {:assistant_delta, id, text})
    {:cont, state}
  end

  defp handle_stream_event({:message, message}, state, opts) do
    parts = AshTranscript.to_parts([message], reasoning: false)

    if Enum.any?(parts, fn
         %{"type" => "step"} -> false
         %{"type" => "text", "text" => text} -> text != ""
         _part -> true
       end) do
      conversation =
        Conversation.append_response!(
          state.conversation,
          %{role: message.role, parts: parts},
          opts
        )

      {:cont, %{state | conversation: conversation}}
    else
      {:cont, state}
    end
  end

  defp handle_stream_event({:error, reason}, _state, _opts), do: {:halt, {:error, reason}}

  defp handle_stream_event({:done, result}, state, _opts), do: {:cont, %{state | result_status: result.status}}

  defp handle_stream_event(_event, state, _opts), do: {:cont, state}

  defp finish(%{result_status: :awaiting_approval} = state, opts) do
    {:ok, Conversation.await_approval!(state.conversation, %{}, opts)}
  end

  defp finish(%{result_status: :complete} = state, opts) do
    {:ok, Conversation.complete!(state.conversation, %{}, opts)}
  end

  defp finish(_state, _opts), do: {:error, :incomplete_response}
end
