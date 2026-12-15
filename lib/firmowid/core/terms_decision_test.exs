defmodule Firmowid.Core.TermsDecisionTest do
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures

  alias Firmowid.Core
  alias Firmowid.Core.Terms
  alias Firmowid.Scope
  alias FirmowidMcp.Utilities.Authenticate
  alias FirmowidWeb.Infrastructure.Plugs.ApiKeyAuthentication

  test "one organization's acceptance does not accept another, and its owner cannot read the other's decisions" do
    owner_a = without_terms_acceptance(admin_fixture())
    owner_b = without_terms_acceptance(admin_fixture())
    organization_a = owner_a.member.organization_id
    organization_b = owner_b.member.organization_id

    owner_a = Core.load_member(owner_a, organization_a)
    owner_b = Core.load_member(owner_b, organization_b)

    assert {:ok, _decision} =
             Core.decide_terms(:accepted, "203.0.113.7", "FirmowidTest/1.0", scope: Scope.new!(owner_a, organization_a))

    assert accepted?(owner_a, organization_a)
    refute accepted?(owner_b, organization_b)

    assert [%{decision: :accepted}] =
             Core.list_terms_decisions!(actor: owner_a, tenant: organization_a)

    assert Core.list_terms_decisions!(actor: owner_b, tenant: organization_a) == []
    assert Core.list_terms_decisions!(actor: owner_b, tenant: organization_b) == []
  end

  test "from the effective day an API key and MCP sign-in are refused for a suspended organization and pass after its owner accepts" do
    pin_terms_today(Terms.effective_on())

    owner = without_terms_acceptance(admin_fixture(%{plan: :przedsiebiorca}))
    organization_id = owner.member.organization_id
    owner = Core.load_member(owner, organization_id)

    key = Core.create_api_key!(%{name: "Skrypt"}, actor: owner, tenant: organization_id)
    plaintext = key.__metadata__.plaintext_api_key

    conn = api_key_conn(plaintext)
    assert conn.halted
    assert conn.status == 401

    conn = owner |> oauth_conn() |> Authenticate.call([])
    assert conn.halted
    assert conn.status == 401

    assert {:ok, _decision} =
             Core.decide_terms(:accepted, "203.0.113.7", "FirmowidTest/1.0", scope: Scope.new!(owner, organization_id))

    conn = api_key_conn(plaintext)
    refute conn.halted
    assert Ash.PlugHelpers.get_tenant(conn) == organization_id

    conn = owner |> oauth_conn() |> Authenticate.call([])
    refute conn.halted
  end

  defp accepted?(actor, organization_id) do
    organization_id
    |> Core.get_organization!(scope: Scope.new!(actor, organization_id))
    |> Ash.load!(:terms_accepted?)
    |> Map.fetch!(:terms_accepted?)
  end

  defp api_key_conn(plaintext) do
    Phoenix.ConnTest.build_conn()
    |> Plug.Conn.put_req_header("authorization", "Bearer #{plaintext}")
    |> ApiKeyAuthentication.call([])
  end

  defp oauth_conn(user) do
    {:ok, token, claims} =
      AshAuthentication.Oauth2Server.Jwt.mint(Firmowid.Oauth2Server,
        sub: user.id,
        client_id: Ash.UUIDv7.generate(),
        scope: "mcp"
      )

    FirmowidMcp.Utilities.AccessToken.store!(token, user)

    Phoenix.ConnTest.build_conn()
    |> Plug.Conn.assign(:oauth_claims, claims)
    |> Ash.PlugHelpers.set_actor(user)
  end
end
