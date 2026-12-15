defmodule FirmowidMcp.RouterTest do
  @moduledoc "Checks bearer refusals of the MCP endpoint over real HTTP."

  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures

  alias AshAuthentication.Oauth2Server.Jwt
  alias Firmowid.Core
  alias Firmowid.Oauth2Server
  alias FirmowidMcp.Utilities.AccessToken

  setup do
    %{user: user_fixture()}
  end

  test "an expired access token is refused while a valid one passes", %{user: user} do
    good = mint_token(user, "mcp")
    assert mcp_request(good).status == 200

    {:ok, expired, _claims} =
      Jwt.mint(Oauth2Server,
        sub: user.id,
        client_id: Ash.UUIDv7.generate(),
        scope: "mcp",
        tenant: user.member.organization_id,
        ttl: -7200
      )

    conn = mcp_request(expired)
    assert conn.status == 401
    assert conn |> get_resp_header("www-authenticate") |> List.first() =~ "token expired"
    refute conn.resp_body =~ "protocolVersion"
  end

  test "an organization API key presented as a bearer token is refused while a valid token passes",
       %{user: user} do
    good = mint_token(user, "mcp")
    assert mcp_request(good).status == 200

    key =
      Core.create_api_key!(%{name: "Skrypt"},
        actor: user,
        tenant: user.member.organization_id
      )

    conn = mcp_request(key.__metadata__.plaintext_api_key)
    assert conn.status == 401
    refute conn.resp_body =~ "protocolVersion"
  end

  defp mint_token(user, scope) do
    {:ok, token, _claims} =
      Jwt.mint(Oauth2Server,
        sub: user.id,
        client_id: Ash.UUIDv7.generate(),
        scope: scope,
        tenant: user.member.organization_id
      )

    AccessToken.store!(token, user)
    token
  end

  defp mcp_request(token) do
    build_conn()
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("accept", "application/json, text/event-stream")
    |> put_req_header("content-type", "application/json")
    |> post(
      "/mcp",
      Jason.encode!(%{
        "jsonrpc" => "2.0",
        "id" => 1,
        "method" => "initialize",
        "params" => %{
          "protocolVersion" => "2025-03-26",
          "capabilities" => %{},
          "clientInfo" => %{"name" => "mcp-http-test", "version" => "1"}
        }
      })
    )
  end
end
