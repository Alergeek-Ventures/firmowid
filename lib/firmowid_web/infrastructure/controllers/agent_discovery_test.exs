defmodule FirmowidWeb.Infrastructure.Controllers.AgentDiscoveryTest do
  use FirmowidWeb.ConnCase, async: true

  alias FirmowidWeb.Core.Endpoint

  describe "GET /.well-known/api-catalog" do
    test "lists the MCP server and the REST API with their descriptions", %{conn: conn} do
      conn = get(conn, "/.well-known/api-catalog")

      assert %{"linkset" => [mcp, api]} = conn |> response(200) |> Jason.decode!()

      assert [%{"href" => mcp_doc}] = mcp["service-doc"]
      assert mcp_doc == Endpoint.url() <> "/funkcje/claude-chatgpt-mcp"

      assert api["anchor"] == Endpoint.url() <> "/api/v1"
      assert [%{"href" => open_api}] = api["service-desc"]
      assert open_api == Endpoint.url() <> "/api/v1/openapi.json"
      assert (Endpoint.url() <> "/funkcje/api") in Enum.map(api["service-doc"], & &1["href"])
    end
  end
end
