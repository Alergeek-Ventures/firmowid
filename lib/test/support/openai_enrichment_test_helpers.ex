defmodule Firmowid.Test.Support.OpenAIEnrichmentTestHelpers do
  @moduledoc """
  Shared helpers for stubbing OpenAI HTTP requests.
  """

  @spec stub_openai_enrichment_request() :: :ok
  def stub_openai_enrichment_request do
    Req.Test.stub(:openai_enrichment, fn conn ->
      Req.Test.json(conn, openai_responses_body("Zakup testowy"))
    end)

    :ok
  end

  @spec start_openai_ex_http_stub() :: {:ok, String.t()}
  def start_openai_ex_http_stub do
    start_http_stub(__MODULE__.OpenAIExHttpStub, "/v1")
  end

  @doc """
  Points OpenaiEx at a local stub that answers document reads with `result`:
  the extracted map as `{:ok, map}`, `{:http_error, status, body}`, or a
  function of the decoded request that returns either. Returns the stub's URL.
  """
  @spec stub_openai_document_extraction(term()) :: {:ok, String.t()}
  def stub_openai_document_extraction(result) do
    previous_openai_ex = Application.get_env(:firmowid, :openai_ex)
    {:ok, base_url} = start_openai_ex_http_stub()
    Application.put_env(:firmowid, :openai_ex, base_url: base_url)
    Application.put_env(:firmowid, :openai_document_result, result)

    ExUnit.Callbacks.on_exit(fn ->
      Application.put_env(:firmowid, :openai_ex, previous_openai_ex)
      Application.delete_env(:firmowid, :openai_document_result)
    end)

    {:ok, base_url}
  end

  @doc "Stubs the reading of a file as cost invoice FV/1/2026 for 100 PLN from \"Supplier Sp. z o.o.\"."
  @spec stub_openai_cost_invoice_extraction() :: {:ok, String.t()}
  def stub_openai_cost_invoice_extraction do
    stub_openai_document_extraction(
      {:ok,
       %{
         "document_type" => "cost_invoice",
         "seller" => "Supplier Sp. z o.o.",
         "invoice_identifier" => "FV/1/2026",
         "sale_date" => "2026-01-10",
         "issue_date" => "2026-01-10",
         "due_date" => "2026-01-24",
         "total_amount" => 100.0,
         "currency" => "PLN",
         "items_list" => [%{"name" => "Service", "quantity" => 1, "price" => 100.0}]
       }}
    )
  end

  @doc """
  Points OpenaiEx at a local stub that answers history reconciliation requests with
  `decide.(prompt)`: the map of the answer.
  """
  @spec stub_openai_history_reconciliation((String.t() -> map())) :: {:ok, String.t()}
  def stub_openai_history_reconciliation(decide) do
    previous_openai_ex = Application.get_env(:firmowid, :openai_ex)
    {:ok, base_url} = start_openai_ex_http_stub()
    Application.put_env(:firmowid, :openai_ex, base_url: base_url)
    Application.put_env(:firmowid, :openai_history_reconciliation, decide)

    ExUnit.Callbacks.on_exit(fn ->
      Application.put_env(:firmowid, :openai_ex, previous_openai_ex)
      Application.delete_env(:firmowid, :openai_history_reconciliation)
    end)

    {:ok, base_url}
  end

  defp start_http_stub(plug, path_suffix) do
    {:ok, pid} = Bandit.start_link(plug: plug, ip: {0, 0, 0, 0}, port: 0, startup_log: false)

    {:ok, {_address, port}} = ThousandIsland.listener_info(pid)
    Process.unlink(pid)

    ExUnit.Callbacks.on_exit(fn ->
      if Process.alive?(pid), do: Process.exit(pid, :normal)
    end)

    {:ok, "http://localhost:#{port}#{path_suffix}"}
  end

  defp openai_responses_body(text) do
    %{
      "id" => "resp-test",
      "object" => "response",
      "created" => 1_745_000_000,
      "model" => "gpt-6-luna",
      "status" => "completed",
      "output" => [
        %{
          "id" => "msg-test",
          "type" => "message",
          "role" => "assistant",
          "content" => [
            %{"type" => "output_text", "text" => text}
          ]
        }
      ],
      "usage" => %{
        "input_tokens" => 10,
        "output_tokens" => 2,
        "total_tokens" => 12
      }
    }
  end

  @spec openai_responses_json(String.t()) :: String.t()
  def openai_responses_json(text \\ "Zakup testowy") do
    Jason.encode!(openai_responses_body(text))
  end
end

defmodule Firmowid.Test.Support.OpenAIEnrichmentTestHelpers.OpenAIExHttpStub do
  @moduledoc """
  Local HTTP stub for OpenaiEx calls.
  """

  import Plug.Conn

  alias Firmowid.Test.Support.OpenAIEnrichmentTestHelpers

  @spec init(keyword()) :: keyword()
  def init(opts), do: opts

  @spec call(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  # Only a document read sends a file or an image.
  # Besides it, only the seller display name request sets `instructions`; descriptions get the default body.
  def call(%Plug.Conn{method: "POST", request_path: "/v1/responses"} = conn, _opts) do
    {:ok, body, conn} = read_body(conn)

    {status, response_json} =
      case Jason.decode!(body) do
        %{"input" => [%{"content" => [%{"type" => type} | _]} | _]} = request
        when type in ["input_file", "input_image"] ->
          document_result(request)

        %{"text" => %{"format" => %{"name" => "history_reconciliation"}}, "input" => prompt} ->
          decide = Application.fetch_env!(:firmowid, :openai_history_reconciliation)

          {200,
           prompt
           |> decide.()
           |> Jason.encode!()
           |> OpenAIEnrichmentTestHelpers.openai_responses_json()}

        %{"instructions" => _} ->
          {200,
           %{"display_name" => "Upload Supplier Sp. z o.o.", "seller_activity" => ""}
           |> Jason.encode!()
           |> OpenAIEnrichmentTestHelpers.openai_responses_json()}

        _ ->
          {200, OpenAIEnrichmentTestHelpers.openai_responses_json()}
      end

    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, response_json)
  end

  def call(conn, _opts) do
    send_resp(conn, 404, "not found")
  end

  defp document_result(request) do
    case Application.fetch_env!(:firmowid, :openai_document_result) do
      result when is_function(result, 1) -> document_response(result.(request))
      result -> document_response(result)
    end
  end

  defp document_response({:ok, extracted}),
    do: {200, extracted |> Jason.encode!() |> OpenAIEnrichmentTestHelpers.openai_responses_json()}

  defp document_response({:http_error, status, body}), do: {status, Jason.encode!(body)}
end
