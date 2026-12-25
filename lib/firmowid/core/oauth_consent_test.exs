defmodule Firmowid.Core.OauthConsentTest do
  @moduledoc """
  Checks that disconnecting a connected AI app takes its access away at once, and
  only in the company the person chose, and that an app set to read only cannot write.
  """

  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.TimetrackerFixtures

  alias Ash.Error.Forbidden
  alias AshAuthentication.Oauth2Server.Authorize
  alias AshAuthentication.Oauth2Server.Jwt
  alias AshAuthentication.Oauth2Server.PKCE
  alias AshAuthentication.Oauth2Server.Register
  alias AshAuthentication.Plug.Helpers
  alias Firmowid.Core
  alias Firmowid.Core.OauthConsent
  alias Firmowid.Oauth2Server
  alias Firmowid.Timetracker.Session
  alias FirmowidMcp.Utilities.AccessToken

  @redirect_uri "https://example.com/oauth/callback"

  setup do
    admin = admin_fixture(%{plan: :przedsiebiorca})
    user = user_in_org_fixture(admin.member.organization_id)

    {:ok, client, _response} =
      Register.register(Oauth2Server, %{
        "client_name" => "Connected apps #{System.unique_integer([:positive])}",
        "redirect_uris" => [@redirect_uri],
        "grant_types" => ["authorization_code", "refresh_token"],
        "response_types" => ["code"],
        "token_endpoint_auth_method" => "none"
      })

    %{admin: admin, user: user, organization_id: admin.member.organization_id, client: client}
  end

  test "disconnecting revokes the app's refresh token and stored access token at once", %{
    user: user,
    organization_id: organization_id,
    client: client
  } do
    tokens = connect_app(user, client, organization_id)
    assert mcp_status(tokens["access_token"]) == 200
    assert [app] = Core.list_connected_apps(user)
    assert app.consent.organization_id == organization_id

    assert :ok = Core.disconnect_connected_app(user, app.consent)

    assert mcp_status(tokens["access_token"]) == 401
    assert %{"error" => "invalid_grant"} = refresh(tokens["refresh_token"], client, 400)
    assert OauthConsent.list!(%{user_id: user.id}, authorize?: false) == []
  end

  test "a disconnect reaches one company and one person only", %{
    user: user,
    organization_id: first_id,
    client: client
  } do
    other = user_in_org_fixture(first_id)

    second_id =
      %{nip: unique_nip(), name: "Druga firma", owner_name: "Druga"}
      |> Core.create_organization!(actor: user)
      |> Ash.Seed.update!(%{billing_plan: :przedsiebiorca})
      |> Map.fetch!(:id)

    first = connect_app(user, client, first_id)
    second = connect_app(user, client, second_id)
    someone_else = connect_app(other, client, first_id)

    first_app =
      Enum.find(Core.list_connected_apps(user), &(&1.consent.organization_id == first_id))

    other_app =
      Enum.find(Core.list_connected_apps(other), &(&1.consent.organization_id == first_id))

    # Somebody else's connection is not the person's to disconnect.
    assert {:error, %Forbidden{}} =
             Core.disconnect_connected_app(user, other_app.consent)

    assert :ok = Core.disconnect_connected_app(user, first_app.consent)

    assert mcp_status(first["access_token"]) == 401
    assert mcp_status(second["access_token"]) == 200
    assert mcp_status(someone_else["access_token"]) == 200
    assert %{"access_token" => _} = refresh(second["refresh_token"], client, 200)
    assert %{"access_token" => _} = refresh(someone_else["refresh_token"], client, 200)
  end

  test "an app set to read only cannot write, until its person allows it again", %{
    admin: admin,
    user: user,
    organization_id: organization_id,
    client: client
  } do
    project = project_fixture(%{organization_id: organization_id})
    user_project_fixture(admin.id, project.id, organization_id)
    session = %{"title" => "Spotkanie", "project_id" => project.id}
    client = Ash.Seed.update!(client, %{cimd_url: "https://example.com/#{client.id}.json"})
    tokens = connect_app(admin, client, organization_id)
    token = tokens["access_token"]
    assert [%{consent: consent}] = Core.list_connected_apps(admin)

    assert {:error, %Forbidden{}} =
             Core.set_connected_app_read_only(user, consent, true)

    assert {:ok, consent} = Core.set_connected_app_read_only(admin, consent, true)

    assert %{"isError" => true, "content" => [%{"text" => text}]} =
             call_tool(token, "start_session", session)

    assert text =~ "Nothing was saved."
    assert text =~ "/ustawienia/integracje/asystenci-ai"
    # The preview itself reads, but its widget issues the invoice.
    assert %{"isError" => true, "content" => [%{"text" => "Nothing was saved." <> _}]} =
             call_tool(token, "preview_sales_invoice")

    assert %{"isError" => false} = call_tool(token, "list_sales_invoices")

    # A client with a metadata document may name itself by its address.
    assert %{"isError" => true, "content" => [%{"text" => ^text}]} =
             admin
             |> mint_token(client.cimd_url, organization_id)
             |> call_tool("start_session", session)

    # The token endpoint takes the client's id in any letter case and repeats it in the token.
    assert %{"access_token" => shouted} =
             refresh(tokens["refresh_token"], %{id: String.upcase(client.id)}, 200)

    assert %{"isError" => true, "content" => [%{"text" => ^text}]} =
             call_tool(shouted, "start_session", session)

    # Another approval, as when the app connects again, keeps the setting.
    Authorize.grant_consent!(Oauth2Server, admin, client, "mcp", tenant: organization_id)
    assert %{"isError" => true} = call_tool(token, "start_session", session)
    assert Session.read!(actor: admin, tenant: organization_id) == []

    assert {:ok, _consent} = Core.set_connected_app_read_only(admin, consent, false)

    assert %{"isError" => false} =
             call_tool(token, "start_session", session)

    assert [_session] = Session.read!(actor: admin, tenant: organization_id)
  end

  test "after disconnecting, the app asks for consent again instead of issuing a code", %{
    user: user,
    organization_id: organization_id,
    client: client
  } do
    verifier = verifier()
    {conn, html} = consent_screen(user, client, verifier)

    _tokens = conn |> approve(html, organization_id) |> exchange_code(client, verifier)

    # An existing consent issues the code without the screen.
    conn = log_in_user(build_conn(), user)
    assert conn |> get(authorize_path(client, verifier)) |> redirected_to(302) =~ @redirect_uri

    assert [app] = Core.list_connected_apps(user)
    assert :ok = Core.disconnect_connected_app(user, app.consent)

    conn = log_in_user(build_conn(), user)

    assert conn |> get(authorize_path(client, verifier)) |> html_response(200) =~
             "consent_request"
  end

  test "a team member working as the account cannot approve a connection, its holder can", %{
    admin: admin,
    organization_id: organization_id,
    client: client
  } do
    verifier = verifier()

    # The screen's sealed request, as the holder would get it; an entry must not approve it.
    {_conn, html} = consent_screen(admin, client, verifier)
    [_, consent_request] = Regex.run(~r/name="consent_request" value="([^"]+)"/, html)

    entered =
      build_conn()
      |> init_test_session(%{})
      |> Helpers.store_in_session(Ash.Seed.update!(admin_fixture(), %{system_role: :superuser}))
      |> post("/admin/rozliczenia/#{organization_id}/impersonacja")

    refusal_screen =
      entered
      |> get(authorize_path(client, verifier))
      |> html_response(200)

    refute refusal_screen =~ "consent_request"

    refusal =
      entered
      |> recycle()
      |> post("/oauth/authorize", %{
        "consent_request" => consent_request,
        "action" => "approve",
        "organization_id" => organization_id
      })
      |> html_response(200)

    refute refusal =~ "consent_request"
    assert OauthConsent.list!(%{user_id: admin.id}, authorize?: false) == []

    assert %{"access_token" => _} = connect_app(admin, client, organization_id)
    assert [app] = Core.list_connected_apps(admin)
    assert app.consent.organization_id == organization_id

    # Tokens issued here would outlive the entry, and one client serves all its users,
    # so an earlier approval does not make the app the customer's during an entry.
    refusal_after_approval =
      entered
      |> recycle()
      |> get(authorize_path(client, verifier))
      |> html_response(200)

    refute refusal_after_approval =~ "consent_request"
  end

  defp connect_app(user, client, organization_id) do
    verifier = verifier()
    {conn, html} = consent_screen(user, client, verifier)

    conn |> approve(html, organization_id) |> exchange_code(client, verifier)
  end

  defp consent_screen(user, client, verifier) do
    conn = log_in_user(build_conn(), user)
    conn = get(conn, authorize_path(client, verifier))

    {conn, html_response(conn, 200)}
  end

  defp authorize_path(client, verifier) do
    "/oauth/authorize?" <>
      URI.encode_query(%{
        "client_id" => client.id,
        "response_type" => "code",
        "redirect_uri" => @redirect_uri,
        "code_challenge" => PKCE.challenge(verifier),
        "code_challenge_method" => "S256",
        "scope" => "mcp"
      })
  end

  defp approve(conn, html, organization_id) do
    [_, consent_request] = Regex.run(~r/name="consent_request" value="([^"]+)"/, html)

    conn =
      conn
      |> recycle()
      |> post("/oauth/authorize", %{
        "consent_request" => consent_request,
        "action" => "approve",
        "organization_id" => organization_id
      })

    conn
    |> redirected_to(302)
    |> URI.parse()
    |> Map.fetch!(:query)
    |> URI.decode_query()
    |> Map.fetch!("code")
  end

  defp exchange_code(code, client, verifier) do
    token_request(%{
      "grant_type" => "authorization_code",
      "code" => code,
      "client_id" => client.id,
      "code_verifier" => verifier
    })
  end

  defp refresh(refresh_token, client, status) do
    token_request(
      %{
        "grant_type" => "refresh_token",
        "refresh_token" => refresh_token,
        "client_id" => client.id
      },
      status
    )
  end

  defp token_request(params, status \\ 200), do: build_conn() |> post("/oauth/token", params) |> json_response(status)

  defp verifier, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

  defp mint_token(user, client_id, organization_id) do
    {:ok, token, _claims} =
      Jwt.mint(Oauth2Server,
        sub: user.id,
        client_id: client_id,
        scope: "mcp",
        tenant: organization_id,
        ttl: 60
      )

    AccessToken.store!(token, user)
    token
  end

  # The MCP endpoint's answer to the access token: 200 while it authorizes a call.
  defp mcp_status(token) do
    mcp(token, "initialize", %{
      "protocolVersion" => "2025-03-26",
      "capabilities" => %{},
      "clientInfo" => %{"name" => "connected-apps", "version" => "1"}
    }).status
  end

  defp call_tool(token, name, input \\ %{}) do
    token
    |> mcp("tools/call", %{"name" => name, "arguments" => %{"input" => input}})
    |> json_response(200)
    |> Map.fetch!("result")
  end

  defp mcp(token, method, params) do
    build_conn()
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("accept", "application/json, text/event-stream")
    |> put_req_header("content-type", "application/json")
    |> post(
      "/mcp",
      Jason.encode!(%{"jsonrpc" => "2.0", "id" => 1, "method" => method, "params" => params})
    )
  end
end
