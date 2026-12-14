defmodule Firmowid.LLM.TelemetryTest do
  use ExUnit.Case, async: true

  alias Firmowid.Core.User
  alias Firmowid.LLM
  alias Firmowid.LLM.Telemetry

  @user_id "0198a1f0-0000-7000-8000-000000000001"
  @organization_id "0198a1f0-0000-7000-8000-000000000002"
  @conversation_id "0198a1f0-0000-7000-8000-000000000003"

  defp turn do
    :assistant
    |> LLM.request_options(
      Telemetry.assistant_attribution(%{id: @conversation_id}, %{
        actor: %User{id: @user_id},
        tenant: @organization_id
      })
    )
    |> Keyword.fetch!(:telemetry)
  end

  defp metadata(extra \\ %{}) do
    Map.merge(
      %{
        provider: :openai,
        model: %{id: "gpt-example", provider: :openai},
        mode: :stream,
        http_status: 200,
        finish_reason: :stop,
        # A streamed request's event, as the assistant's: one flat map. On our own provider
        # key OpenRouter charges nothing and reports the provider's bill as the upstream cost.
        usage: %{
          input_tokens: 1200,
          output_tokens: 300,
          provider_cost: %{cost: 0, byok: true, upstream_cost: 0.0036},
          input_cost: 0.0012,
          output_cost: 0.0024,
          total_cost: 0
        },
        # ReqLLM adds these two only when raw payloads are switched on.
        request_payload: %{messages: [%{role: :user, content: "Ile zapłaciła Acme Sp. z o.o.?"}]},
        response_payload: %{text: "Acme Sp. z o.o. zapłaciła 1 230 zł."},
        extra_metadata: Keyword.fetch!(turn(), :extra_metadata)
      },
      extra
    )
  end

  defp marked(feature, attribution) do
    metadata(%{
      extra_metadata: feature |> Telemetry.marker(attribution) |> Keyword.fetch!(:extra_metadata)
    })
  end

  defp measurements, do: %{duration: System.convert_time_unit(1500, :millisecond, :native)}

  test "a turn is marked with its feature, the user, the organization and its own trace" do
    first = turn()
    second = turn()

    assert %{
             feature: :assistant,
             user_id: @user_id,
             organization_id: @organization_id,
             conversation_id: @conversation_id
           } = first[:extra_metadata][:firmowid_llm]

    assert first[:extra_metadata][:firmowid_llm].trace_id !=
             second[:extra_metadata][:firmowid_llm].trace_id
  end

  test "a finished model call becomes a generation of that user and organization" do
    metadata = metadata()
    context = metadata.extra_metadata.firmowid_llm

    assert {@user_id, properties} = Telemetry.generation(:stop, measurements(), metadata)

    assert properties["feature"] == "assistant"
    assert properties["$ai_trace_id"] == context.trace_id
    assert properties["$ai_session_id"] == @conversation_id
    assert properties["$ai_span_name"] == "assistant_turn"
    assert properties["$ai_provider"] == "openai"
    assert properties["$ai_model"] == "gpt-example"
    assert properties["$ai_input_tokens"] == 1200
    assert properties["$ai_output_tokens"] == 300
    assert properties["$ai_input_cost_usd"] == 0.0012
    assert properties["$ai_output_cost_usd"] == 0.0024
    assert properties["$ai_total_cost_usd"] == 0.0036
    assert properties["$ai_latency"] == 1.5
    assert properties["$ai_http_status"] == 200
    assert properties["$ai_stream"] == true
    assert properties["$ai_is_error"] == false
    assert properties["auth_state"] == "identified"
    assert properties["$groups"] == %{"organization" => @organization_id}
  end

  test "on our own provider keys through OpenRouter we pay the provider's bill and OpenRouter's fee" do
    metadata =
      metadata(%{
        usage:
          Map.merge(metadata().usage, %{
            total_cost: 0.0002,
            provider_cost: %{cost: 0.0002, byok: true, upstream_cost: 0.0036}
          })
      })

    assert {_user_id, properties} = Telemetry.generation(:stop, measurements(), metadata)
    assert_in_delta properties["$ai_total_cost_usd"], 0.0038, 1.0e-9
  end

  test "a request that is not streamed reports the counters ReqLLM nests under its tokens" do
    usage = %{
      tokens: %{
        input_tokens: 10,
        output_tokens: 5,
        provider_cost: %{cost: 0, byok: true, upstream_cost: 0.002}
      },
      input_cost: 0.00001,
      output_cost: 0.00002,
      total_cost: 0
    }

    assert {_user_id, properties} =
             Telemetry.generation(:stop, measurements(), metadata(%{mode: :sync, usage: usage}))

    assert properties["$ai_input_tokens"] == 10
    assert properties["$ai_output_tokens"] == 5
    assert properties["$ai_total_cost_usd"] == 0.002
  end

  test "a call attributed only to an organization, or to no one, keeps no person profile" do
    assert {"organization:" <> @organization_id, properties} =
             Telemetry.generation(
               :stop,
               measurements(),
               marked(:item_suggestions, %{organization_id: @organization_id})
             )

    assert properties["feature"] == "item_suggestions"
    assert properties["$ai_span_name"] == "item_suggestions"
    assert properties["$process_person_profile"] == false
    assert properties["auth_state"] == "system"
    assert properties["$groups"] == %{"organization" => @organization_id}
    refute Map.has_key?(properties, "$ai_session_id")

    assert {distinct_id, properties} =
             Telemetry.generation(:stop, measurements(), marked(:item_suggestions, %{}))

    assert distinct_id =~ ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/
    assert properties["$process_person_profile"] == false
    assert properties["auth_state"] == "system"
    refute Map.has_key?(properties, "$groups")
    refute Map.has_key?(properties, "$ai_session_id")
  end

  test "a generation never carries the conversation's content" do
    {_distinct_id, properties} = Telemetry.generation(:stop, measurements(), metadata())

    refute Map.has_key?(properties, "$ai_input")
    refute Map.has_key?(properties, "$ai_output_choices")
    refute inspect(properties) =~ "Acme"
  end

  test "a failed model call reports the kind of error, never its message" do
    error = %RuntimeError{message: "request for Acme Sp. z o.o. failed"}

    {_distinct_id, properties} =
      Telemetry.generation(
        :exception,
        measurements(),
        metadata(%{error: error, http_status: 500, finish_reason: :error, usage: nil})
      )

    assert properties["$ai_is_error"] == true
    assert properties["$ai_error"] == "RuntimeError"
    assert properties["$ai_http_status"] == 500
    refute Map.has_key?(properties, "$ai_input_tokens")
    refute inspect(properties) =~ "Acme"
  end

  test "model calls made outside Firmowid.LLM are not reported" do
    assert nil ==
             Telemetry.generation(:stop, measurements(), Map.delete(metadata(), :extra_metadata))

    assert nil ==
             Telemetry.generation(
               :stop,
               measurements(),
               metadata(%{extra_metadata: %{other: true}})
             )
  end

  test "the handler ignores events it cannot use instead of raising" do
    assert :ok == Telemetry.handle_event([:req_llm, :request, :stop], %{}, %{}, nil)

    assert :ok ==
             Telemetry.handle_event([:req_llm, :request, :stop], measurements(), metadata(), nil)
  end
end
