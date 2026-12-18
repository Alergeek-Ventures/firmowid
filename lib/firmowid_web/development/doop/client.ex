if Code.ensure_loaded?(PhoenixStorybook) do
  defmodule FirmowidWeb.Development.Doop.Client do
    @moduledoc """
    Doop's MCP server over streamable HTTP, as the Doop tasks use it: `DOOP_URL` (default
    #{inspect("https://doop.alergeek.cloud")}) and the agent key in `DOOP_KEY`.
    """

    @default_url "https://doop.alergeek.cloud"
    @agent "firmowid"

    defmodule Error do
      @moduledoc """
      A request to Doop that failed: Req's error (refused, timed out, too many redirects) or an
      HTTP error status, such as 429 from Doop's rate limit. Mix prints it as its own error.
      """
      defexception [:message, mix: true]
    end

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

    @doc """
    Uploads a file as an asset of the canvas and returns its permanent URL: Doop's one-time upload
    URL takes the file as curl's `-T` would.
    """
    @spec upload(t(), String.t(), Path.t()) :: {:ok, String.t()} | {:error, String.t()}
    def upload(client, canvas, path) do
      case put_file(client, "upload_asset", %{canvas_id: canvas, local_file: true}, path) do
        {:ok, %{"url" => url}} ->
          {:ok, url}

        {:ok, answer} ->
          {:error, "Doop upload of #{Path.basename(path)}: unexpected answer #{inspect(answer, limit: 5)}"}

        {:error, message} ->
          {:error, message}
      end
    end

    @doc """
    Uploads a font file into the font library the canvas designs with, where it replaces the file
    of the same family, weight and style; frames that name the family get its `@font-face`.
    """
    @spec upload_font(t(), String.t(), %{path: Path.t(), family: String.t()}) ::
            :ok | {:error, String.t()}
    def upload_font(client, canvas, %{path: path, family: family}) do
      args = %{canvas_id: canvas, local_file: true, file_name: Path.basename(path)}

      # Doop reads the family from the file; one the CSS does not name would picture nothing.
      case put_file(client, "upload_font", args, path) do
        {:ok, %{"ok" => true, "family" => ^family}} ->
          :ok

        {:ok, answer} ->
          {:error, "Doop upload_font of #{Path.basename(path)}: unexpected answer #{inspect(answer, limit: 5)}"}

        {:error, message} ->
          {:error, message}
      end
    end

    # Doop takes at most 15 uploads a minute per account, so each one is followed by a pause that
    # keeps a run of them under it.
    # sobelow_skip ["Traversal.FileModule"]
    # A development task: the path is a file of the app's priv/static that a component shows.
    defp put_file(client, tool, args, path) do
      result =
        with {:ok, %{json: %{"upload_url" => upload_url}}} <- call(client, tool, args),
             {:ok, %{status: status, body: body}} when status in 200..299 <-
               Req.put(upload_url, body: File.read!(path), retry: false, decode_body: false),
             {:ok, answer} <- Jason.decode(body) do
          {:ok, answer}
        else
          {:ok, %{status: status, body: body}} ->
            {:error, "#{status} #{String.slice(body, 0, 500)}"}

          {:error, %{__exception__: true} = error} ->
            {:error, Exception.message(error)}

          {:error, message} ->
            {:error, message}

          {:ok, answer} ->
            {:error, "unexpected answer #{inspect(answer, limit: 5)}"}
        end

      Process.sleep(4_100)

      with {:error, message} <- result,
           do: {:error, "Doop #{tool} of #{Path.basename(path)}: #{message}"}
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
        case Req.post(client.url,
               json: Map.put(body, :jsonrpc, "2.0"),
               headers: headers,
               decode_body: false,
               retry: false,
               receive_timeout: 180_000
             ) do
          {:ok, %{status: status} = response} when status < 400 ->
            response

          {:ok, response} ->
            raise Error, "Doop MCP #{response.status}: #{String.slice(response.body, 0, 500)}"

          {:error, exception} ->
            raise Error, "Doop MCP: #{Exception.message(exception)}"
        end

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
