if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule FirmowidWeb.Development.Doop.Client do
    @moduledoc """
    Doop's MCP server over streamable HTTP, as the Doop tasks use it: `DOOP_URL` (default
    #{inspect("https://doop.alergeek.cloud")}) and the agent key in `DOOP_KEY`.
    """

    @default_url "https://doop.alergeek.cloud"
    @agent "firmowid"

    @enforce_keys [:url, :key]
    defstruct [:url, :key, :session, protocol: "2025-03-26"]

    @type t :: %__MODULE__{}
    @type result :: %{text: String.t(), json: term(), images: [binary()]}

    @doc "Opens an MCP session with the Doop at `DOOP_URL`."
    @spec connect() :: t()
    def connect do
      key =
        System.get_env("DOOP_KEY") ||
          Mix.raise("Set DOOP_KEY to a Doop agent key (and DOOP_URL for another Doop).")

      client = %__MODULE__{
        url: String.trim_trailing(System.get_env("DOOP_URL", @default_url), "/") <> "/mcp",
        key: key
      }

      {response, client} =
        rpc(client, %{
          id: 1,
          method: "initialize",
          params: %{
            protocolVersion: client.protocol,
            capabilities: %{},
            clientInfo: %{name: @agent, version: "1"}
          }
        })

      client = %{
        client
        | protocol: get_in(response, ["result", "protocolVersion"]) || client.protocol
      }

      {_none, client} = rpc(client, %{method: "notifications/initialized"})
      client
    end

    @doc """
    Calls a tool. Its text answer is `text`, decoded into `json` when it starts with JSON
    (Doop often follows the JSON with prose); images come back as PNG binaries.
    """
    @spec call(t(), String.t(), map()) :: {:ok, result()} | {:error, String.t()}
    def call(client, tool, args) do
      {response, _client} =
        rpc(client, %{
          id: System.unique_integer([:positive, :monotonic]),
          method: "tools/call",
          params: %{name: tool, arguments: Map.put(args, :agent_name, @agent)}
        })

      case response do
        %{"error" => error} ->
          {:error, inspect(error)}

        %{"result" => %{"content" => content} = result} ->
          text =
            Enum.map_join(
              for(%{"type" => "text", "text" => text} <- content, do: text),
              "\n",
              & &1
            )

          images = for %{"type" => "image", "data" => data} <- content, do: Base.decode64!(data)

          cond do
            result["isError"] -> {:error, text}
            json_error?(text) -> {:error, text}
            true -> {:ok, %{text: text, json: json(text), images: images}}
          end
      end
    end

    @doc "Like `call/3`, raising on an error."
    @spec call!(t(), String.t(), map()) :: result()
    def call!(client, tool, args) do
      case call(client, tool, args) do
        {:ok, result} -> result
        {:error, message} -> Mix.raise("Doop #{tool}: #{message}")
      end
    end

    defp json_error?(text), do: match?(%{"error" => _error}, json(text))

    defp json(text) do
      trimmed = String.trim_leading(text)

      with true <- String.starts_with?(trimmed, ["{", "["]),
           close = if(String.starts_with?(trimmed, "{"), do: "}", else: "]"),
           {position, _length} <- trimmed |> :binary.matches(close) |> List.last(),
           {:ok, json} <- Jason.decode(binary_part(trimmed, 0, position + 1)) do
        json
      else
        _not_json -> nil
      end
    end

    defp rpc(client, body) do
      headers =
        [authorization: "Bearer #{client.key}", accept: "application/json, text/event-stream"] ++
          if(client.session,
            do: ["mcp-session-id": client.session, "mcp-protocol-version": client.protocol],
            else: []
          )

      response =
        Req.post!(client.url,
          json: Map.put(body, :jsonrpc, "2.0"),
          headers: headers,
          decode_body: false,
          retry: false,
          receive_timeout: 180_000
        )

      if response.status >= 400,
        do: Mix.raise("Doop MCP #{response.status}: #{String.slice(response.body, 0, 500)}")

      client = %{
        client
        | session: client.session || List.first(Req.Response.get_header(response, "mcp-session-id"))
      }

      {decode(response, body), client}
    end

    defp decode(_response, body) when not is_map_key(body, :id), do: nil

    defp decode(response, %{id: id}) do
      if String.contains?(
           List.first(Req.Response.get_header(response, "content-type"), ""),
           "text/event-stream"
         ) do
        response.body
        |> String.split("\n")
        |> Enum.flat_map(fn
          "data:" <> data -> [Jason.decode!(data)]
          _line -> []
        end)
        |> Enum.find(&(&1["id"] == id))
      else
        Jason.decode!(response.body)
      end
    end
  end
end
