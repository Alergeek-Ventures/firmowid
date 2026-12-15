defmodule FirmowidWeb.Admin.Controllers.ImpersonationTest do
  @moduledoc """
  Checks that entering a customer's account and ending that entry leave a register
  of the team's access.
  """

  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures

  alias AshAuthentication.Jwt
  alias AshAuthentication.Plug.Helpers
  alias Firmowid.Core
  alias Firmowid.Core.SupportAccess
  alias Firmowid.S3Client
  alias FirmowidWeb.Infrastructure.UserAuth

  test "entering an account records who entered, as whom, and the token's latest end", %{
    conn: conn
  } do
    superuser = superuser_fixture()
    owner = admin_fixture()
    organization_id = owner.member.organization_id

    signed_in =
      conn
      |> init_test_session(%{})
      |> Helpers.store_in_session(superuser)
      |> post("/admin/rozliczenia/#{organization_id}/impersonacja")

    assert redirected_to(signed_in) == "/fakturowanie"

    assert [access] = SupportAccess.list_register(organization_id, superuser)
    assert access.team_member_id == superuser.id
    assert access.team_member_email == to_string(superuser.email)
    assert access.owner_id == owner.id
    assert access.owner_email == to_string(owner.email)
    assert access.organization_id == organization_id
    assert %DateTime{} = access.started_at
    assert access.ended_at == nil

    {:ok, claims} = Jwt.peek(get_session(signed_in, :user_token))
    assert DateTime.to_unix(access.expires_at) == claims["exp"]
    assert claims["exp"] - claims["iat"] == 60 * 60
  end

  test "an entry stops authorizing the impersonated session once its token expires", %{conn: conn} do
    superuser = superuser_fixture()
    owner = admin_fixture()
    organization_id = owner.member.organization_id

    enter = fn ->
      conn
      |> init_test_session(%{})
      |> Helpers.store_in_session(superuser)
      |> post("/admin/rozliczenia/#{organization_id}/impersonacja")
    end

    signed_in = enter.()
    early_id = get_session(signed_in, UserAuth.support_access_session_key())

    {impersonated, _organizations} = UserAuth.load_member(owner, get_session(signed_in))
    assert UserAuth.impersonation_valid?(impersonated)

    expired =
      Ash.Resource.put_metadata(
        impersonated,
        :token_claims,
        Map.put(impersonated.__metadata__.token_claims, "exp", System.system_time(:second) - 1)
      )

    refute UserAuth.impersonation_valid?(expired)

    late_id = get_session(enter.(), UserAuth.support_access_session_key())

    register = fn ->
      organization_id |> SupportAccess.list_register(superuser) |> Map.new(&{&1.id, &1})
    end

    Ash.Seed.update!(
      register.()[late_id],
      %{expires_at: DateTime.shift(DateTime.utc_now(), minute: -1)},
      tenant: organization_id
    )

    :ok = SupportAccess.end_entry(early_id, organization_id)
    :ok = SupportAccess.end_entry(late_id, organization_id)
    ended = register.()

    # Ended before its expiry, the entry keeps the current time; noticed only after
    # it, it ends at the expiry, so the register never shows a later end.
    assert abs(DateTime.diff(ended[early_id].ended_at, DateTime.utc_now())) <= 5
    assert ended[late_id].ended_at == ended[late_id].expires_at
  end

  test "returning and signing out end the entry they belong to, once", %{conn: conn} do
    superuser = superuser_fixture()
    owner = admin_fixture()
    organization_id = owner.member.organization_id

    first_entry =
      conn
      |> init_test_session(%{})
      |> Helpers.store_in_session(superuser)
      |> post("/admin/rozliczenia/#{organization_id}/impersonacja")

    [first] = SupportAccess.list_register(organization_id, superuser)
    assert first.ended_at == nil

    returned = delete(first_entry, "/admin/impersonacja")

    assert redirected_to(returned) == "/admin/rozliczenia/#{organization_id}"
    first = reload(first.id, organization_id, superuser)
    assert %DateTime{} = first_ended_at = first.ended_at

    second_entry = post(returned, "/admin/rozliczenia/#{organization_id}/impersonacja")
    assert redirected_to(second_entry) == "/fakturowanie"

    assert [second, reloaded_first] = SupportAccess.list_register(organization_id, superuser)
    assert reloaded_first.id == first.id
    assert reloaded_first.ended_at == first_ended_at
    assert second.ended_at == nil

    signed_out = delete(second_entry, "/wyloguj")

    assert redirected_to(signed_out) == "/"
    assert %DateTime{} = reload(second.id, organization_id, superuser).ended_at
    assert reload(first.id, organization_id, superuser).ended_at == first_ended_at

    assert :ok = SupportAccess.end_entry(first.id, organization_id)
    assert reload(first.id, organization_id, superuser).ended_at == first_ended_at

    # The owner's session can change the organization it prefers during the entry
    # (the organization switcher); the row's organization is fixed when it starts.
    second_company_id = admin_fixture().member.organization_id
    Core.join_organization!(owner.id, second_company_id, :admin, nil)
    another_superuser = superuser_fixture()

    third_entry =
      conn
      |> init_test_session(%{})
      |> Helpers.store_in_session(another_superuser)
      |> post("/admin/rozliczenia/#{organization_id}/impersonacja")

    third =
      organization_id
      |> SupportAccess.list_register(another_superuser)
      |> Enum.find(&(&1.team_member_id == another_superuser.id))

    switched =
      post(third_entry, "/organizacja/przelacz", %{"organizacja" => second_company_id})

    assert redirected_to(switched) == "/fakturowanie"
    assert get_session(switched, UserAuth.organization_session_key()) == second_company_id

    returned_after_switch = delete(switched, "/admin/impersonacja")

    assert redirected_to(returned_after_switch) == "/admin/rozliczenia/#{organization_id}"
    assert %DateTime{} = reload(third.id, organization_id, another_superuser).ended_at
  end

  test "organization admins and employees cannot start an impersonation entry" do
    admin = admin_fixture()
    own_organization_id = admin.member.organization_id
    foreign_admin = admin_fixture()
    foreign_organization_id = foreign_admin.member.organization_id
    employee = user_in_org_fixture(own_organization_id)

    # A superuser witness only reads the register below; it never enters.
    witness = superuser_fixture()

    cases = [
      {"organization admin targeting own organization", admin, own_organization_id},
      {"organization admin targeting a foreign organization", admin, foreign_organization_id},
      {"employee targeting own organization", employee, own_organization_id}
    ]

    for {label, actor, target_organization_id} <- cases do
      conn =
        build_conn()
        |> init_test_session(%{})
        |> Helpers.store_in_session(actor)
        |> post("/admin/rozliczenia/#{target_organization_id}/impersonacja")

      assert redirected_to(conn) == "/", label
      assert get_session(conn, "impersonator_token") == nil, label
      assert get_session(conn, UserAuth.support_access_session_key()) == nil, label

      assert get_session(conn, UserAuth.support_access_organization_session_key()) == nil, label
    end

    assert SupportAccess.list_register(own_organization_id, witness) == []
    assert SupportAccess.list_register(foreign_organization_id, witness) == []
  end

  test "a support attachment opens for a superuser but not for an organization admin of its organization" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    attachment_id = Ash.UUID.generate()
    filename = "zalacznik.txt"
    key = "#{organization_id}/zgloszenia/#{attachment_id}/#{filename}"
    %Req.Response{status: 200} = S3Client.upload_binary!("support attachment test file", key)

    path = "/admin/zgloszenia/#{organization_id}/#{attachment_id}/#{filename}"

    opened =
      build_conn()
      |> init_test_session(%{})
      |> Helpers.store_in_session(superuser_fixture())
      |> get(path)

    assert redirected_to(opened) =~ key

    denied =
      build_conn()
      |> init_test_session(%{})
      |> Helpers.store_in_session(admin)
      |> get(path)

    assert redirected_to(denied) == "/"
  end

  defp superuser_fixture, do: Ash.Seed.update!(admin_fixture(), %{system_role: :superuser})

  defp reload(access_id, organization_id, superuser) do
    organization_id
    |> SupportAccess.list_register(superuser)
    |> Enum.find(&(&1.id == access_id))
  end
end
