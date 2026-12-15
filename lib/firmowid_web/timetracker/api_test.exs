defmodule FirmowidWeb.Timetracker.ApiTest do
  @moduledoc "Checks OAuth scope enforcement and tenancy of the timetracker JSON:API over HTTP."

  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.TimetrackerFixtures

  alias Firmowid.Oauth2Server
  alias FirmowidMcp.Utilities.AccessToken

  setup do
    user = user_fixture()
    organization_id = user.member.organization_id
    other_admin = admin_fixture()
    other_organization_id = other_admin.member.organization_id

    own_session =
      session_fixture(%{
        organization_id: organization_id,
        user_id: user.id,
        title: "Own session"
      })

    other_session =
      session_fixture(%{
        organization_id: other_organization_id,
        user_id: other_admin.id,
        title: "Other organization session"
      })

    %{
      user: user,
      organization_id: organization_id,
      own_session: own_session,
      other_session: other_session
    }
  end

  test "api and mcp scopes refuse each other's routes, session JWTs refuse both, correct tokens pass",
       %{user: user} do
    api_token = mint_token(user, "api")
    mcp_token = mint_token(user, "mcp")
    {:ok, session_token, _claims} = AshAuthentication.Jwt.token_for_user(user)

    assert list_sessions(api_token).status == 200
    assert mcp_request(mcp_token).status == 200

    assert json_response(list_sessions(mcp_token), 403) == %{
             "error" => "insufficient_scope",
             "scope" => "api"
           }

    assert json_response(mcp_request(api_token), 403) == %{
             "error" => "insufficient_scope",
             "scope" => "mcp"
           }

    api_conn = list_sessions(session_token)
    assert api_conn.status == 401
    refute api_conn.resp_body =~ "Own session"

    mcp_conn = mcp_request(session_token)
    assert mcp_conn.status == 401
    refute mcp_conn.resp_body =~ "protocolVersion"
  end

  test "the sessions list returns only the own organization's records, another organization's id is 404",
       %{user: user, own_session: own_session, other_session: other_session} do
    api_token = mint_token(user, "api")

    conn = list_sessions(api_token)
    assert conn.status == 200
    %{"data" => data} = Jason.decode!(conn.resp_body)
    assert Enum.map(data, & &1["id"]) == [own_session.id]
    refute conn.resp_body =~ other_session.title

    # The API has no show route; PATCH fetches by id through the current-session
    # read, which is scoped to the acting member.
    patched =
      api_request(api_token, :patch, "/api/timetracker/sessions/#{other_session.id}", %{
        "data" => %{
          "type" => "session",
          "id" => other_session.id,
          "attributes" => %{"title" => "Hijacked session"}
        }
      })

    assert patched.status == 404
    refute patched.resp_body =~ other_session.title

    renamed =
      api_request(api_token, :patch, "/api/timetracker/sessions/#{own_session.id}", %{
        "data" => %{
          "type" => "session",
          "id" => own_session.id,
          "attributes" => %{"title" => "Renamed own session"}
        }
      })

    assert renamed.status == 200
    assert renamed.resp_body =~ "Renamed own session"
  end

  defp mint_token(user, scope) do
    {:ok, token, _claims} =
      AshAuthentication.Oauth2Server.Jwt.mint(Oauth2Server,
        sub: user.id,
        client_id: Ash.UUIDv7.generate(),
        scope: scope,
        tenant: user.member.organization_id
      )

    AccessToken.store!(token, user)
    token
  end

  defp list_sessions(token), do: token |> api_conn() |> get("/api/timetracker/sessions")

  defp api_request(token, :patch, path, body) do
    token
    |> api_conn()
    |> put_req_header("content-type", "application/vnd.api+json")
    |> patch(path, body)
  end

  defp api_conn(token) do
    build_conn()
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("accept", "application/vnd.api+json")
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
          "clientInfo" => %{"name" => "api-scope-test", "version" => "1"}
        }
      })
    )
  end
end
