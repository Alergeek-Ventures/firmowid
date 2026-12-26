defmodule FirmowidMcp.Router do
  @moduledoc "Native AshAi MCP transport with feature-owned, optional LiveView presentations."
  @behaviour Plug

  import Plug.Conn

  alias AshAi.Mcp.Router, as: Transport
  alias Firmowid.Core
  alias FirmowidMcp.BankData
  alias FirmowidMcp.FileParams
  alias FirmowidMcp.Ksef
  alias FirmowidMcp.Privacy
  alias FirmowidMcp.Runtime
  alias FirmowidMcp.Utilities.ReadOnlyConnection
  alias FirmowidMcp.Widgets
  alias FirmowidWeb.Auth.Components.ClientLogo

  require Logger

  # The instructions and the tool call opening a preview read-only.
  @widget_refused " A preview is refused as well, because its widget can issue the document."

  @security_schemes [%{"type" => "oauth2", "scopes" => ["mcp"]}]

  @impl true
  @doc "Initializes the explicit tool and resource allowlists."
  @spec init(keyword()) :: keyword()
  def init(opts) do
    opts
    |> Keyword.put(:otp_app, :firmowid)
    |> Keyword.put(:mcp_name, "Firmowid")
    |> Keyword.put(:instructions, FirmowidMcp.instructions())
    |> Keyword.put(:tool_argument_transformer, &__MODULE__.tool_arguments/3)
    |> Keyword.put(:mcp_icons, &__MODULE__.server_icons/1)
    |> Transport.init()
  end

  @impl true
  @doc "Preserves native protocol validation/envelopes and decorates successful presentations."
  @spec call(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  def call(conn, opts) do
    claims = conn.assigns[:oauth_claims]

    context =
      (Ash.PlugHelpers.get_context(conn) || %{})
      |> Map.merge(
        FirmowidMcp.Invoicing.action_context(),
        fn
          :shared, existing, required -> Map.merge(existing, required)
        end
      )
      # The verified client app, for the analytics of its tool calls (FirmowidMcp.Telemetry).
      |> Map.put(:mcp_client, ClientLogo.app(claims["client_id"]))
      # The connection the call belongs to, which the person may have set to read only.
      |> Map.put(:oauth_connection, {claims["tenant"], claims["client_id"]})
      # A session the member creates through an MCP tool call names this path in analytics.
      |> Map.put(:analytics_source, :mcp)

    conn
    |> Ash.PlugHelpers.set_context(context)
    |> put_resp_header("cache-control", "no-store")
    |> log_unknown_resource()
    |> register_before_send(&decorate_response/1)
    |> Transport.call(opts)
  end

  # A published ChatGPT app keeps the widget URIs its review approved, so a host asking for
  # an address this server does not serve shows only "Couldn't open Firmowid". Log it.
  defp log_unknown_resource(conn) do
    requests =
      case conn.body_params do
        %{"_json" => requests} when is_list(requests) -> requests
        request -> [request]
      end

    for %{"method" => "resources/read", "params" => %{"uri" => uri}} <- requests,
        is_nil(Widgets.for_resource(uri)) do
      Logger.warning("MCP resources/read of an unknown resource: #{inspect(uri)}")
    end

    conn
  end

  defp decorate_response(conn) do
    case Jason.decode(conn.resp_body || "") do
      {:ok, response} ->
        response = decorate(response, conn.body_params, conn)
        %{conn | resp_body: Jason.encode!(response)}

      _ ->
        conn
    end
  end

  defp decorate(responses, %{"_json" => requests}, conn) when is_list(responses) do
    requests_by_id = requests |> Enum.filter(&is_map/1) |> Enum.group_by(& &1["id"])

    Enum.map(responses, fn response ->
      # Duplicate IDs cannot safely associate optional metadata with a request.
      case Map.get(requests_by_id, response["id"]) do
        [request] -> decorate(response, request, conn)
        _ambiguous_or_missing -> decorate(response, %{}, conn)
      end
    end)
  end

  defp decorate(%{"result" => %{"tools" => tools}} = response, _request, _conn) do
    put_in(response, ["result", "tools"], Enum.map(tools, &tool_metadata/1))
  end

  defp decorate(%{"result" => %{"contents" => contents}} = response, _request, _conn) do
    put_in(response, ["result", "contents"], Enum.map(contents, &resource_metadata/1))
  end

  defp decorate(%{"result" => %{"resources" => resources}} = response, _request, _conn) do
    put_in(response, ["result", "resources"], Enum.map(resources, &resource_metadata/1))
  end

  defp decorate(%{"result" => %{"isError" => false}} = response, request, conn) do
    response =
      update_in(response, ["result"], fn result ->
        result
        |> Ksef.status_result(request)
        |> BankData.result(request, conn)
        |> Privacy.result()
      end)

    with %{"method" => "tools/call", "params" => %{"name" => name} = params} <- request,
         app when not is_nil(app) <- Widgets.for_tool(name) do
      arguments = params["arguments"] || %{}

      update_in(response, ["result", "_meta"], fn meta ->
        Map.put(meta || %{}, "firmowid/app", Runtime.mount_metadata(conn, app, arguments))
      end)
    else
      _not_a_widget -> response
    end
  end

  # An error may repeat a value of the record or of the arguments.
  defp decorate(%{"result" => %{"content" => _content}} = response, _request, _conn),
    do: update_in(response, ["result"], &Privacy.result/1)

  defp decorate(response, _request, _conn), do: response

  @doc """
  Runs before every tool: refuses a write of a read-only connection, moves file arguments back
  under `input` (`FirmowidMcp.FileParams`) and refuses PESEL.
  """
  @spec tool_arguments(struct(), map(), map()) :: {:ok, map()} | {:error, String.t()}
  def tool_arguments(tool, arguments, context) do
    # A widget's tool only reads, but the widget it opens issues the document.
    widget? = Widgets.for_tool(to_string(tool.name)) != nil
    reads? = Keyword.get(tool.annotations || [], :read_only_hint) == true

    case (widget? or not reads?) && read_only_connection(context) do
      %{} = app ->
        {:error,
         ReadOnlyConnection.refusal(context.actor, app) <>
           if(widget?, do: @widget_refused, else: "")}

      _may_run ->
        Privacy.validate_arguments(tool, FileParams.arguments(tool, arguments), context)
    end
  end

  defp read_only_connection(%{actor: user, context: %{oauth_connection: {organization_id, client_id}}}),
    do: Core.read_only_connection(user, organization_id, client_id)

  @doc "Returns the app favicon as the server icon, read per request from the endpoint's runtime URL."
  @spec server_icons(keyword()) :: [map()]
  def server_icons(_opts) do
    [
      %{
        "src" => FirmowidMcp.endpoint().url() <> "/images/favicon.png",
        "mimeType" => "image/png",
        "sizes" => ["601x601"]
      }
    ]
  end

  defp tool_metadata(%{"name" => name} = tool) do
    tool =
      tool
      |> FileParams.schema()
      |> Map.new(fn
        {key, schema} when key in ["inputSchema", "outputSchema"] ->
          {key, Privacy.schema(schema, key == "inputSchema")}

        pair ->
          pair
      end)
      |> Map.put("securitySchemes", @security_schemes)
      |> update_in(["_meta"], &Map.put(&1 || %{}, "securitySchemes", @security_schemes))

    case Widgets.for_tool(name) do
      nil ->
        tool

      app ->
        uri = app.resource_uri()

        tool
        |> put_in(["inputSchema", "properties", "language"], Runtime.language_schema())
        |> update_in(
          ["_meta"],
          &Map.merge(&1, %{"ui" => %{"resourceUri" => uri}, "openai/outputTemplate" => uri})
        )
    end
  end

  defp resource_metadata(resource) do
    if app = Widgets.for_resource(resource["uri"]) do
      metadata = Runtime.resource_metadata(app)
      Map.update(resource, "_meta", metadata, &Map.merge(&1, metadata))
    else
      resource
    end
  end
end
