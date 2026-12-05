defmodule Firmowid.OpenAIClient do
  @moduledoc """
  Calls the OpenAI API through openai_ex without letting the request reach logs
  or errors, since requests carry organizations' documents and entries.
  """

  @doc """
  Calls `api.create/2` of an openai_ex API module, such as `OpenaiEx.Responses`
  or `OpenaiEx.Decisions`, waiting `receive_timeout` milliseconds for the
  answer. Errors carry no request.
  """
  @spec create(module(), map(), timeout()) :: {:ok, map()} | {:error, Exception.t()}
  def create(api, request, receive_timeout) do
    case create_unlogged(api, request, receive_timeout) do
      {:ok, response} -> {:ok, response}
      # A connection error carries the request.
      {:error, error} -> {:error, %{error | request: nil}}
    end
  end

  # openai_ex logs an unexpected connection error with the whole request body,
  # in the calling process, so the warnings of this call are not logged.
  defp create_unlogged(api, request, receive_timeout) do
    Logger.put_process_level(self(), :error)
    api.create(client(receive_timeout), request)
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
