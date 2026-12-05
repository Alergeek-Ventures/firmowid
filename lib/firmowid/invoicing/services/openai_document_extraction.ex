defmodule Firmowid.Invoicing.Services.OpenAIDocumentExtraction do
  @moduledoc """
  Reads the data a JSON schema asks for from an uploaded document (a PDF, an
  image or a Word file) with OpenAI, through the Responses API.
  """

  alias Firmowid.Invoicing.Services.OpenAIStructuredResponse

  @type document :: %{data: binary(), content_type: String.t()}

  @doc """
  Returns the answer that follows `schema`, `{:error, :invalid_document}`
  when OpenAI cannot read the file, or `{:error, :invalid_response}` when the
  answer is not JSON. The schema must meet the rules of strict
  structured outputs: every property required (nullable through a `"null"`
  type) and `additionalProperties: false` in every object.
  """
  @spec extract(document(), map(), String.t()) :: {:ok, map()} | {:error, term()}
  def extract(document, schema, instructions) do
    input = [%{role: "user", content: [document_input(document)]}]
    format = %{type: "json_schema", name: "document", strict: true, schema: schema}

    case OpenAIStructuredResponse.request(instructions(document, instructions), input, format,
           model: "gpt-6.1-terra",
           # An invoice with a few hundred line items still fits.
           max_output_tokens: 16_000,
           # A long PDF takes longer to read than the default minute.
           receive_timeout: 120_000
         ) do
      {:ok, answer} ->
        {:ok, answer}

      {:error, %OpenaiEx.Error{} = error} ->
        if file_rejected?(error), do: {:error, :invalid_document}, else: {:error, error}

      # A refusal or an answer cut off at the token limit is not JSON. The
      # decode error holds the answer, data from the document, so it is dropped.
      {:error, %Jason.DecodeError{}} ->
        {:error, :invalid_response}
    end
  end

  # A photo or a scan may come sideways or upside down, with no orientation tag to say so.
  defp instructions(%{content_type: "image/" <> _}, instructions) do
    String.trim_trailing(instructions) <>
      "\n- The image may be rotated by 90, 180 or 270 degrees; read the document in its upright orientation\n"
  end

  defp instructions(_document, instructions), do: instructions

  defp document_input(%{content_type: "image/" <> _ = content_type, data: data}) do
    %{type: "input_image", image_url: data_url(content_type, data), detail: "high"}
  end

  defp document_input(%{content_type: content_type, data: data}) do
    %{
      type: "input_file",
      filename: "document.#{content_type |> MIME.extensions() |> List.first("bin")}",
      file_data: data_url(content_type, data)
    }
  end

  defp data_url(content_type, data), do: "data:#{content_type};base64,#{Base.encode64(data)}"

  # OpenAI rejects a corrupt file, or one of a type it cannot read, with an
  # error about the input (an unreadable image comes without the parameter).
  defp file_rejected?(%OpenaiEx.Error{status_code: 400, param: param}) do
    is_nil(param) or String.starts_with?(param, "input")
  end

  defp file_rejected?(_error), do: false
end
