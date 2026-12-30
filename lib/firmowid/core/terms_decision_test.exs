defmodule Firmowid.Core.TermsDecisionTest do
  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures

  alias Firmowid.Assistant.Memory
  alias Firmowid.Core
  alias Firmowid.Core.Organization
  alias Firmowid.Core.Terms
  alias Firmowid.Core.TermsDecision
  alias Firmowid.LLM
  alias Firmowid.Scope
  alias FirmowidMcp.Utilities.Authenticate
  alias FirmowidWeb.Infrastructure.Plugs.ApiKeyAuthentication

  require Ash.Query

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

  # Who works on which day, in the app, with an API key and over MCP alike.
  for {who, announced, in_effect} <- [
        {:accepted_previous, :works, :held},
        {:registered_under_previous, :works, :held},
        {:accepted_previous_and_refused_new, :works, :held},
        {:accepted_new_only, :works, :works},
        {:registered_under_new, :works, :works},
        {:registered_under_new_and_refused_it, :works, :held},
        {:refused_previous_and_accepted_new, :works, :works},
        {:refused_previous, :held, :held},
        {:accepted_neither, :held, :held}
      ] do
    test "#{who}: #{announced} once the new version is announced, #{in_effect} from its effective day" do
      previous_day = Terms.binding_since(~D[2000-01-01])
      owner = owner!(unquote(who))
      key = api_key!(owner)

      # Before the previous version took effect nobody was held.
      assert access(owner, key, Date.add(previous_day, -1)) == :works
      assert access(owner, key, previous_day) == unquote(announced)
      assert access(owner, key, Date.add(Terms.effective_on(), -1)) == unquote(announced)
      assert access(owner, key, Terms.effective_on()) == unquote(in_effect)
      assert access(owner, key, Date.add(Terms.effective_on(), 30)) == unquote(in_effect)

      # The AI features, which the accepted texts allow, follow the same days.
      assert ai_features(owner, Date.add(Terms.effective_on(), -1)) == unquote(announced)
      assert ai_features(owner, Terms.effective_on()) == unquote(in_effect)
    end
  end

  defp owner!(:registered_under_new), do: admin_fixture(%{plan: :przedsiebiorca})

  defp owner!(:registered_under_previous), do: without_terms_acceptance(owner!(:registered_under_new))

  defp owner!(:accepted_neither), do: without_terms_acceptance(owner!(:registered_under_new), nil)

  defp owner!(:accepted_previous), do: decided!(owner!(:accepted_neither), Terms.previous_version(), :accepted)

  defp owner!(:refused_previous), do: decided!(owner!(:accepted_neither), Terms.previous_version(), :rejected)

  defp owner!(:accepted_new_only), do: decided!(owner!(:accepted_neither), Terms.version(), :accepted)

  defp owner!(:accepted_previous_and_refused_new), do: decided!(owner!(:accepted_previous), Terms.version(), :rejected)

  defp owner!(:registered_under_new_and_refused_it),
    do: decided!(owner!(:registered_under_new), Terms.version(), :rejected)

  defp owner!(:refused_previous_and_accepted_new), do: decided!(owner!(:refused_previous), Terms.version(), :accepted)

  defp decided!(owner, version, decision) do
    Ash.Seed.seed!(TermsDecision, %{
      organization_id: owner.member.organization_id,
      user_id: owner.id,
      version: version,
      decision: decision,
      ip_address: "203.0.113.7"
    })

    owner
  end

  defp access(owner, key, day) do
    pin_terms_today(day)

    case {held_in_app?(owner), api_key_conn(key).halted, Authenticate.call(oauth_conn(owner), []).halted} do
      {false, false, false} -> :works
      {true, true, true} -> :held
      mixed -> mixed
    end
  end

  defp held_in_app?(owner) do
    case build_conn() |> log_in_user(owner) |> get(~p"/skrzynka") do
      %{status: 200} ->
        false

      conn ->
        redirected_to(conn) == ~p"/zmiana-regulaminu" or flunk("led to #{redirected_to(conn)}")
    end
  end

  # The assistant's model, its memory, the features that background jobs run, and the filter
  # of the triggers that queue such jobs.
  defp ai_features(owner, day) do
    pin_terms_today(day)
    organization_id = owner.member.organization_id
    owner = Core.load_member(owner, organization_id)
    scope = Scope.new!(owner, organization_id)

    case {assistant_model?(scope), Memory.available?(owner), LLM.allowed?(organization_id), in_filter?(organization_id)} do
      {true, true, true, true} -> :works
      {false, false, false, false} -> :held
      mixed -> mixed
    end
  end

  defp in_filter?(organization_id) do
    Organization
    |> Ash.Query.filter(id == ^organization_id and binding_terms_accepted?)
    |> Ash.exists?(authorize?: false)
  end

  defp assistant_model?(scope) do
    match?({"openrouter:" <> _model, _options}, LLM.assistant_choice(scope))
  rescue
    MatchError -> false
  end

  defp api_key!(owner) do
    owner = Core.load_member(owner, owner.member.organization_id)

    key =
      Core.create_api_key!(%{name: "Skrypt"}, actor: owner, tenant: owner.member.organization_id)

    key.__metadata__.plaintext_api_key
  end

  defp accepted?(actor, organization_id) do
    organization_id
    |> Core.get_organization!(scope: Scope.new!(actor, organization_id))
    |> Ash.load!(:terms_accepted?)
    |> Map.fetch!(:terms_accepted?)
  end

  defp api_key_conn(plaintext) do
    build_conn()
    |> put_req_header("authorization", "Bearer #{plaintext}")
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

    build_conn()
    |> assign(:oauth_claims, claims)
    |> Ash.PlugHelpers.set_actor(user)
  end
end
