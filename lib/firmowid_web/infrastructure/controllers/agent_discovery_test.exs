defmodule FirmowidWeb.Infrastructure.Controllers.AgentDiscoveryTest do
  use FirmowidWeb.ConnCase, async: true

  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Infrastructure.Controllers.AgentDiscovery
  alias FirmowidWeb.Landing.Utilities.Guides

  describe "without_pages/2" do
    test "drops only the lines linking to the given pages" do
      text = """
      ## Poradnik

      - [Najem](https://firmowid.pl/poradnik/najem-ksef): faktura za czynsz
      - [Najem w praktyce](https://firmowid.pl/poradnik/najem-ksef-praktyka): inny adres
      - [Limit](https://firmowid.pl/poradnik/limit-10000-ksef): limit 10 000 zł
      """

      result = AgentDiscovery.without_pages(text, ["/poradnik/najem-ksef"])

      refute result =~ "(https://firmowid.pl/poradnik/najem-ksef)"
      assert result =~ "/poradnik/najem-ksef-praktyka"
      assert result =~ "/poradnik/limit-10000-ksef"
      assert result =~ "## Poradnik"
    end

    test "keeps the text when nothing is scheduled" do
      assert AgentDiscovery.without_pages("# Firmowid\n", []) == "# Firmowid\n"
    end
  end

  describe "GET /llms.txt" do
    test "serves llms.txt without the pages scheduled for later", %{conn: conn} do
      conn = get(conn, ~p"/llms.txt")
      body = response(conn, 200)

      assert body =~ "# Firmowid"
      assert get_resp_header(conn, "content-type") == ["text/plain; charset=utf-8"]

      for path <- Guides.scheduled_paths(), do: refute(body =~ "firmowid.pl#{path})")
    end
  end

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
