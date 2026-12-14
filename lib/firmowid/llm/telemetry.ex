defmodule Firmowid.LLM.Telemetry do
  @moduledoc """
  Reports every model request made through `Firmowid.LLM` to PostHog LLM analytics
  as an `$ai_generation` event: the feature, the model, token counts, cost, duration
  and outcome.

  The events carry no content. The prompts, the answers, tool arguments and tool
  results never leave the application; only the numbers above do, together with the
  stable user and organization IDs the other server-side events use, or none when the
  caller gave no attribution. A failed call reports the kind of error, not its message.

  One turn of an assistant conversation is one trace, and the conversation is its
  session, so the cost of a question is the sum of the calls its tools needed. The
  other features report each request under the trace their caller gave, or a new one,
  and without a session.

  The data comes from ReqLLM's own request events. `Firmowid.LLM.request_options/2`
  marks a request with its feature and attribution; model calls made outside
  `Firmowid.LLM` are ignored.
  """

  @events [[:req_llm, :request, :stop], [:req_llm, :request, :exception]]
  @context_key :firmowid_llm

  @typedoc """
  Who a request is reported for: the user and its organization, the assistant's
  conversation, and the trace that groups the requests of one turn. `span` names what
  the model was called for, by default the feature.
  """
  @type attribution :: %{
          optional(:user_id) => String.t(),
          optional(:organization_id) => String.t(),
          optional(:conversation_id) => String.t(),
          optional(:trace_id) => String.t(),
          optional(:span) => String.t()
        }

  @doc "Attaches the reporter once at application startup."
  @spec attach() :: :ok | {:error, :already_exists}
  def attach, do: :telemetry.attach_many(__MODULE__, @events, &__MODULE__.handle_event/4, nil)

  @doc """
  Returns the ReqLLM option that marks a request made for `feature`, so that its
  events carry `attribution` and the feature itself.
  """
  @spec marker(Firmowid.LLM.feature(), attribution()) :: keyword()
  def marker(feature, attribution) do
    [extra_metadata: %{@context_key => Map.put(attribution, :feature, feature)}]
  end

  @doc """
  Returns the attribution of the requests of one turn of `conversation`, run in
  `scope`, or of the assistant's other work on it, which `span` names. Each call starts a
  new trace.
  """
  @spec assistant_attribution(
          %{:id => term(), optional(atom()) => term()},
          Firmowid.Scope.t(),
          String.t()
        ) :: attribution()
  def assistant_attribution(
        %{id: conversation_id},
        %{actor: %{id: user_id}, tenant: organization_id},
        span \\ "assistant_turn"
      ) do
    %{
      user_id: to_string(user_id),
      organization_id: to_string(organization_id),
      conversation_id: to_string(conversation_id),
      trace_id: Ash.UUID.generate(),
      span: span
    }
  end

  @doc "Captures a finished or failed request. Never raises: telemetry must not break a request."
  @spec handle_event([atom()], map(), map(), nil) :: :ok
  def handle_event([:req_llm, :request, outcome], measurements, metadata, nil) do
    with {distinct_id, properties} <- generation(outcome, measurements, metadata),
         true <- enabled?() do
      PostHog.bare_capture("$ai_generation", distinct_id, properties)
    end

    :ok
  rescue
    _error -> :ok
  catch
    _kind, _reason -> :ok
  end

  @doc """
  Builds the distinct ID and the properties of the `$ai_generation` event for a
  ReqLLM request event, or `nil` when the request did not come through
  `Firmowid.LLM`.

  A request with a user is reported for that user. One with only an organization is
  reported as `"organization:" <> id`, as the other server-side events do, and one
  with neither gets a fresh random ID. Both the latter keep no person profile.
  """
  @spec generation(:stop | :exception, map(), map()) :: {String.t(), map()} | nil
  def generation(outcome, measurements, %{extra_metadata: %{@context_key => attribution}} = metadata) do
    properties =
      %{
        "$ai_trace_id" => attribution[:trace_id] || Ash.UUID.generate(),
        "$ai_span_name" => attribution[:span] || Atom.to_string(attribution.feature),
        "feature" => Atom.to_string(attribution.feature),
        "$ai_provider" => provider(metadata),
        "$ai_model" => model(metadata),
        "$ai_latency" => latency(measurements),
        "$ai_http_status" => metadata[:http_status],
        "$ai_stream" => metadata[:mode] == :stream,
        "$ai_is_error" => outcome == :exception,
        "$ai_error" => error_kind(outcome, metadata[:error]),
        "surface" => "app"
      }
      |> put_session(attribution)
      |> put_identity(attribution)
      |> Map.merge(usage(metadata[:usage]))
      |> Map.reject(fn {_key, value} -> is_nil(value) end)

    {distinct_id(attribution), properties}
  end

  def generation(_outcome, _measurements, _metadata), do: nil

  # A conversation is the assistant's session; a single request has none.
  defp put_session(properties, %{conversation_id: conversation_id}) when is_binary(conversation_id),
    do: Map.put(properties, "$ai_session_id", conversation_id)

  defp put_session(properties, _attribution), do: properties

  defp put_identity(properties, %{user_id: user_id} = attribution) when is_binary(user_id) do
    properties
    |> Map.put("auth_state", "identified")
    |> put_groups(attribution)
  end

  # A job or a company API key has no person, so PostHog gets the organization (or a
  # random ID) as the distinct ID and keeps the event out of person profiles.
  defp put_identity(properties, attribution) do
    properties
    |> Map.put("$process_person_profile", false)
    |> Map.put("auth_state", "system")
    |> put_groups(attribution)
  end

  defp put_groups(properties, %{organization_id: organization_id}) when is_binary(organization_id),
    do: Map.put(properties, "$groups", %{"organization" => organization_id})

  defp put_groups(properties, _attribution), do: properties

  defp distinct_id(%{user_id: user_id}) when is_binary(user_id), do: user_id

  defp distinct_id(%{organization_id: organization_id}) when is_binary(organization_id),
    do: "organization:" <> organization_id

  defp distinct_id(_attribution), do: Ash.UUID.generate()

  defp provider(%{provider: provider}) when not is_nil(provider), do: to_string(provider)
  defp provider(_metadata), do: nil

  defp model(%{model: %{id: id}}) when is_binary(id), do: id
  defp model(%{model: model}) when is_binary(model), do: model
  defp model(_metadata), do: nil

  defp latency(%{duration: duration}) when is_integer(duration),
    do: System.convert_time_unit(duration, :native, :millisecond) / 1000

  defp latency(_measurements), do: nil

  # ReqLLM reports the counters either normalized flat or under the :tokens key.
  defp usage(usage) when is_map(usage) do
    tokens = usage[:tokens] || usage

    %{
      "$ai_input_tokens" => tokens[:input_tokens],
      "$ai_output_tokens" => tokens[:output_tokens],
      "$ai_input_cost_usd" => usage[:input_cost],
      "$ai_output_cost_usd" => usage[:output_cost],
      "$ai_total_cost_usd" => total_cost(tokens, usage)
    }
  end

  defp usage(_usage), do: %{}

  # On our own provider keys (BYOK) the provider bills us the upstream cost and OpenRouter its
  # own fee as the total, so we pay both; on OpenRouter's credits the total is the whole charge.
  # The provider cost sits either flat or under the :tokens key, like the counters.
  defp total_cost(tokens, usage) do
    case tokens[:provider_cost] || usage[:provider_cost] do
      %{byok: true, upstream_cost: cost} when is_number(cost) -> (usage[:total_cost] || 0) + cost
      _provider_cost -> usage[:total_cost]
    end
  end

  # An error message can quote the request, so only the kind of error is reported.
  defp error_kind(:exception, %module{}), do: inspect(module)

  defp error_kind(:exception, reason) when is_atom(reason) and not is_nil(reason), do: Atom.to_string(reason)

  defp error_kind(:exception, _reason), do: "error"
  defp error_kind(_outcome, _error), do: nil

  defp enabled? do
    match?(%{enabled: true}, PostHog.config())
  rescue
    _error -> false
  end
end
