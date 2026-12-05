defmodule Firmowid.Invoicing.Services.OpenAIStructuredResponse do
  @moduledoc """
  Asks an OpenAI model, through the Responses API, for a JSON object that
  follows a schema, optionally after a required web search from Poland.
  """

  alias OpenaiEx.Responses

  @doc """
  Returns the decoded JSON answer. Raises when the request fails or the answer
  is not JSON. Takes the options of `request/4`.
  """
  @spec request!(String.t(), String.t() | [map()], map(), keyword()) :: map()
  def request!(instructions, input, format, opts) do
    case request(instructions, input, format, opts) do
      {:ok, answer} -> answer
      {:error, error} -> raise error
    end
  end

  @doc """
  Returns the decoded JSON answer, or the error of the request or of decoding it.

  ## Options

    * `:model` - defaults to the small `"gpt-6-luna"`
    * `:max_output_tokens` - for an answer longer than the default 1000 tokens
      allow, which would otherwise be cut off
    * `:web_search` - `"low" | "medium"` (the search context size) makes the
      model search the web first
    * `:receive_timeout` - in milliseconds, defaults to 60 seconds
  """
  @spec request(String.t(), String.t() | [map()], map(), keyword()) ::
          {:ok, map()} | {:error, Exception.t()}
  def request(instructions, input, format, opts) do
    request = %{
      model: Keyword.get(opts, :model, "gpt-6-luna"),
      reasoning: %{effort: "none"},
      # Web search calls count towards this limit.
      max_output_tokens: Keyword.get(opts, :max_output_tokens, 1000),
      instructions: instructions,
      input: input,
      text: %{format: format}
    }

    request =
      case Keyword.get(opts, :web_search) do
        nil ->
          request

        # Left to choose, the model often skips the search and guesses from the name.
        context_size ->
          Map.merge(request, %{
            tools: [
              %{
                type: "web_search",
                search_context_size: context_size,
                user_location: %{type: "approximate", country: "PL"}
              }
            ],
            tool_choice: "required"
          })
      end

    case create_response(request, Keyword.get(opts, :receive_timeout, 60_000)) do
      {:ok, response} ->
        response
        |> Map.fetch!("output")
        |> Enum.filter(&(&1["type"] == "message"))
        |> Enum.flat_map(& &1["content"])
        |> Enum.map_join(&(&1["text"] || ""))
        |> Jason.decode()

      # A connection error carries the request, and with it the documents sent.
      {:error, error} ->
        {:error, %{error | request: nil}}
    end
  end

  # openai_ex logs an unexpected connection error with the whole request body,
  # in the calling process, so the warnings of this call are not logged.
  defp create_response(request, receive_timeout) do
    Logger.put_process_level(self(), :error)
    Responses.create(client(receive_timeout), request)
  after
    Logger.delete_process_level(self())
  end

  defp client(receive_timeout) do
    openai =
      :firmowid
      |> Application.get_env(:openai_api_key)
      |> OpenaiEx.new()
      |> OpenaiEx.with_receive_timeout(receive_timeout)

    case Application.get_env(:firmowid, :openai_ex, [])[:base_url] do
      base_url when is_binary(base_url) and base_url != "" ->
        OpenaiEx.with_base_url(openai, base_url)

      _ ->
        openai
    end
  end
end
