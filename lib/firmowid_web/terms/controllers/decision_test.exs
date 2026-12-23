defmodule FirmowidWeb.Terms.Controllers.DecisionTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures

  alias AshAuthentication.Plug.Helpers
  alias Firmowid.Core
  alias Firmowid.Core.Terms
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidWeb.Inbox.Utilities.Queue

  # The inbox item shows only before the version takes effect; pin today before it
  # so the test does not rot once the real effective day passes.
  setup do
    pin_terms_today(Date.add(Terms.effective_on(), -1))
    :ok
  end

  test "the owner records their decision with the request's IP and user agent and the inbox item goes; a member, an impersonated session and an unknown value record nothing",
       %{conn: conn} do
    owner = without_terms_acceptance(admin_fixture())
    organization_id = owner.member.organization_id
    employee = user_in_org_fixture(organization_id)

    owner = Core.load_member(owner, organization_id)
    scope = Scope.new!(owner, organization_id)
    organization = Core.get_organization!(organization_id, scope: scope)
    item_id = "terms-#{Terms.version()}"

    assert Enum.any?(
             Queue.items(:company, scope, organization, LocalDate.today()),
             &(&1.id == item_id)
           )

    assert decisions(owner, organization_id) == []

    # A member of the company is refused and records nothing.
    conn =
      conn
      |> recycle()
      |> log_in_user(employee)
      |> post(decision_path(), %{"decyzja" => "akceptuje"})

    assert redirected_to(conn) == ~p"/zmiana-regulaminu"
    assert decisions(owner, organization_id) == []

    # A superuser entered as the owner is refused too: only the owner decides.
    superuser = Ash.Seed.update!(admin_fixture(), %{system_role: :superuser})

    entered =
      build_conn()
      |> init_test_session(%{})
      |> Helpers.store_in_session(superuser)
      |> post("/admin/rozliczenia/#{organization_id}/impersonacja")

    conn = post(entered, decision_path(), %{"decyzja" => "akceptuje"})
    assert redirected_to(conn) == ~p"/zmiana-regulaminu"
    assert decisions(owner, organization_id) == []

    # The owner decides; the record carries the IP and browser of that request.
    conn =
      build_conn()
      |> log_in_user(owner)
      |> put_req_header("cf-connecting-ip", "203.0.113.7")
      |> put_req_header("user-agent", "FirmowidTest/1.0")
      |> post(decision_path(), %{"decyzja" => "akceptuje"})

    assert redirected_to(conn) == ~p"/skrzynka"

    assert [
             %{
               decision: :accepted,
               version: version,
               ip_address: "203.0.113.7",
               user_agent: "FirmowidTest/1.0",
               user_id: user_id
             } = recorded
           ] = decisions(owner, organization_id)

    assert version == Terms.version()
    assert user_id == owner.id
    assert recorded.organization_id == organization_id

    refute Enum.any?(
             Queue.items(:company, scope, organization, LocalDate.today()),
             &(&1.id == item_id)
           )

    # A value nobody offered records nothing instead of crashing.
    conn =
      build_conn()
      |> log_in_user(owner)
      |> post(decision_path(), %{"decyzja" => "jeszcze-nie-wiem"})

    assert ~p"/zmiana-regulaminu" == redirected_to(conn)
    assert [%{decision: :accepted}] = decisions(owner, organization_id)
  end

  defp decision_path, do: ~p"/zmiana-regulaminu/decyzja"

  defp decisions(actor, organization_id), do: Core.list_terms_decisions!(actor: actor, tenant: organization_id)
end
