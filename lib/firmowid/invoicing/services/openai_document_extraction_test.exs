defmodule Firmowid.Invoicing.Services.OpenAIDocumentExtractionTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Firmowid.Invoicing.Services.OpenAIDocumentExtraction

  # The test config points OpenaiEx at a closed local port, so the request fails
  # with a connection error, which openai_ex logs as a warning together with the
  # request. Tests log only errors, which would hide that warning either way.
  setup do
    level = Logger.level()
    Logger.configure(level: :warning)
    on_exit(fn -> Logger.configure(level: level) end)
  end

  test "a connection error leaves no part of the document in the log or the returned error" do
    data = "%PDF-1.4\nFaktura FV/1/2026, Acme Sp. z o.o., NIP 1234567890\n%%EOF\n"
    encoded = Base.encode64(data)

    schema = %{
      type: "object",
      properties: %{title: %{type: ["string", "null"]}},
      required: ["title"],
      additionalProperties: false
    }

    {result, log} =
      with_log(fn ->
        OpenAIDocumentExtraction.extract(
          %{data: data, content_type: "application/pdf"},
          schema,
          "Read the document."
        )
      end)

    assert {:error, %OpenaiEx.Error{request: nil} = error} = result
    refute log =~ encoded
    refute inspect(error, limit: :infinity, printable_limit: :infinity) =~ encoded
  end
end
