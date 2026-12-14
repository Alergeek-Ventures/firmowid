defmodule Firmowid.Invoicing.Services.OpenAIStructuredResponse do
  @moduledoc """
  Asks the model of an AI feature, through OpenRouter, for a JSON object that
  follows a schema, optionally after a native web search.

  Document reads still go through OpenAI's Responses API, which openai_ex serves
  for `Firmowid.Invoicing.Services.OpenAIDocumentExtraction`.
  """

  alias Firmowid.LLM
  alias Firmowid.OpenAIClient
  alias OpenaiEx.Responses

  @doc """
  Returns the decoded JSON answer of `feature`. Raises when the request fails
  or the answer does not follow the schema. Takes the options of `request/5`.
  """
  @spec request!(LLM.feature(), String.t(), String.t(), map(), keyword()) :: map()
  def request!(feature, instructions, prompt, schema, opts) do
    case request(feature, instructions, prompt, schema, opts) do
      {:ok, answer} -> answer
      {:error, error} -> raise error
    end
  end

  @doc """
  Returns the decoded JSON answer, or the error of the request or of an answer
  that does not follow `schema`, which must be a JSON schema with string keys.

  ## Options

    * `:web_search` - `true` makes the model search the web first, with the
      model provider's own search
    * `:max_output_tokens` - for an answer longer than the default 1000 tokens
      allow, which would otherwise be cut off
    * `:receive_timeout` - in milliseconds, defaults to 60 seconds
    * `:attribution` - who the request's telemetry event is reported for, such as
      `%{organization_id: organization_id}`; without it it names only the feature
  """
  @spec request(LLM.feature(), String.t(), String.t(), map(), keyword()) ::
          {:ok, map()} | {:error, Exception.t()}
  def request(feature, instructions, prompt, schema, opts) do
    messages = [
      ReqLLM.Context.system(instructions(instructions, opts)),
      ReqLLM.Context.user(prompt)
    ]

    options =
      [
        reasoning_effort: :none,
        # A web search's results count towards this limit.
        max_tokens: Keyword.get(opts, :max_output_tokens, 1000),
        receive_timeout: Keyword.get(opts, :receive_timeout, 60_000),
        # One attempt, as before: the callers' jobs retry themselves, and the counterparty
        # cleanup must finish within its task's timeout.
        max_retries: 0,
        # A cut-off or mangled answer is an error, never a partial object: ReqLLM would
        # otherwise close a cut-off JSON and return the items it got so far.
        output_validation: :strict,
        json_repair: false
      ]
      |> Keyword.merge(LLM.request_options(feature, Keyword.get(opts, :attribution, %{})))
      |> Keyword.update!(:provider_options, &(&1 ++ provider_options(opts)))

    case ReqLLM.generate_object(LLM.model(feature), messages, schema, options) do
      {:ok, response} -> {:ok, ReqLLM.Response.object(response)}
      {:error, error} -> {:error, LLM.without_data(error)}
    end
  rescue
    # Preparing the request raises, e.g. without an API key; the caller decides how to fail.
    error in ReqLLM.Error.Invalid.Parameter -> {:error, error}
  end

  # Left to choose, the model often skips the search and guesses from the name, or now and then
  # searches a dozen times, until the output limit leaves no room for the answer. OpenRouter
  # passes no limit of searches to OpenAI, so the instructions set it.
  defp instructions(instructions, opts) do
    if Keyword.get(opts, :web_search, false),
      do:
        String.trim_trailing(instructions) <>
          "\n\nAlways search the web before you answer: one search, at most three when the first finds nothing.",
      else: instructions
  end

  # The schema goes as a strict JSON schema instead of a forced tool call. A
  # search always uses the model provider's own: OpenRouter's default engine is
  # Exa, which the Data Processing Terms do not list.
  defp provider_options(opts) do
    plugins =
      if Keyword.get(opts, :web_search, false),
        do: [openrouter_plugins: [%{id: "web", engine: "native"}]],
        else: []

    [openrouter_structured_output_mode: :json_schema] ++ plugins
  end

  @doc """
  Reads a document with OpenAI's Responses API. Returns the decoded JSON answer,
  or the error of the request or of decoding it.

  ## Options

    * `:model` - defaults to the small `"gpt-6-luna"`
    * `:max_output_tokens` - for an answer longer than the default 1000 tokens
      allow, which would otherwise be cut off
    * `:receive_timeout` - in milliseconds, defaults to 60 seconds
  """
  @spec request(String.t(), String.t() | [map()], map(), keyword()) ::
          {:ok, map()} | {:error, Exception.t()}
  def request(instructions, input, format, opts) do
    request = %{
      model: Keyword.get(opts, :model, "gpt-6-luna"),
      reasoning: %{effort: "none"},
      max_output_tokens: Keyword.get(opts, :max_output_tokens, 1000),
      instructions: instructions,
      input: input,
      text: %{format: format},
      # Nothing is kept on OpenAI's side beyond its abuse-monitoring logs.
      store: false
    }

    case OpenAIClient.create(Responses, request, Keyword.get(opts, :receive_timeout, 60_000)) do
      {:ok, response} ->
        response
        |> Map.fetch!("output")
        |> Enum.filter(&(&1["type"] == "message"))
        |> Enum.flat_map(& &1["content"])
        |> Enum.map_join(&(&1["text"] || ""))
        |> Jason.decode()

      {:error, _error} = error ->
        error
    end
  end
end
