defmodule FirmowidWeb.Organization.Controllers.SwitchTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.InvoicingFixtures, only: [seed_sales_invoice!: 2]
  import Phoenix.LiveViewTest

  alias Firmowid.Assistant
  alias Firmowid.Core
  alias Firmowid.Scope

  setup do
    # Sable owns her first organization and joins a second one as an admin; each
    # organization has one employee only it sees.
    sable = admin_fixture(%{name: "Sable Orin"})
    first_id = sable.member.organization_id
    user_in_org_fixture(first_id, %{name: "Ada Pierwsza"})

    other_admin = admin_fixture()
    second_id = other_admin.member.organization_id
    user_in_org_fixture(second_id, %{name: "Bob Drugi"})

    invite =
      Core.create_invite!(%{role: :admin},
        scope: scope_for(other_admin)
      )

    Core.consume_invite!(invite, %{name: "Sable Orin"}, tenant: second_id, actor: sable)

    %{sable: sable, other_admin: other_admin, first_id: first_id, second_id: second_id}
  end

  test "switching shows only the selected organization's data", %{
    conn: conn,
    sable: sable,
    first_id: first_id
  } do
    conn = log_in_user(conn, sable)

    # The organization joined last is the default one.
    {:ok, _lv, html} = live(conn, ~p"/zarzadzanie/pracownicy")
    assert html =~ "Bob Drugi"
    refute html =~ "Ada Pierwsza"

    conn = post(conn, ~p"/organizacja/przelacz", %{"organizacja" => first_id})
    assert redirected_to(conn) == ~p"/fakturowanie"

    {:ok, _lv, html} = conn |> recycle() |> live(~p"/zarzadzanie/pracownicy")
    assert html =~ "Ada Pierwsza"
    refute html =~ "Bob Drugi"
  end

  test "a foreign organization is rejected in the switch request and the session",
       %{conn: conn, sable: sable} do
    foreign_id = admin_fixture(%{name: "Obcy Admin"}).member.organization_id
    conn = log_in_user(conn, sable)

    conn = post(conn, ~p"/organizacja/przelacz", %{"organizacja" => foreign_id})
    assert redirected_to(conn) == ~p"/fakturowanie"
    assert get_session(conn, "organization_id") != foreign_id

    # A session naming a foreign organization falls back to the user's default one.
    conn = conn |> recycle() |> Plug.Test.init_test_session(%{"organization_id" => foreign_id})
    {:ok, _lv, html} = live(conn, ~p"/zarzadzanie/pracownicy")
    assert html =~ "Bob Drugi"
    refute html =~ "Obcy Admin"
  end

  test "a link from an e-mail opens the assistant with a question about the invoice in its organization",
       %{
         conn: conn,
         sable: sable,
         other_admin: other_admin,
         first_id: first_id,
         second_id: second_id
       } do
    first_id
    |> Core.get_organization!(authorize?: false)
    |> Core.update_organization_billing_plan!(%{billing_plan: :przedsiebiorca}, authorize?: false)

    scope = Scope.new!(sable, first_id)
    invoice = seed_sales_invoice!(%{invoice_number: "FV/1"}, scope: scope)
    link = ~p"/organizacja/#{first_id}/sprzedazowe/#{invoice.id}?asystent=ksef"

    # A signed-out person signs in first and comes back to the link.
    signed_out = get(conn, link)
    assert redirected_to(signed_out) =~ "/zaloguj"
    assert get_session(signed_out, :return_to) == link

    # The organization joined last, not the invoice's one, is the one she works in.
    conn = conn |> log_in_user(sable) |> get(~p"/fakturowanie")
    assert get_session(conn, "organization_id") == second_id

    conn = conn |> recycle() |> get(link)
    assert get_session(conn, "organization_id") == first_id

    {:ok, page, _html} = conn |> recycle() |> live(redirected_to(conn))
    assistant = find_live_child(page, "assistant-page")

    # The view queues the answer in its own process; no model answers here.
    Process.put(:oban_testing, :manual)

    :sys.replace_state(assistant.pid, fn state ->
      Process.put(:oban_testing, :manual)
      state
    end)

    # The browser restores the tab's last conversation, and does it again when it reconnects.
    restore = fn conversation_id ->
      render_hook(assistant, "restore", %{"open" => true, "conversation_id" => conversation_id})
      render(page)
      render(assistant)
    end

    restore.("new")
    assert_patch(page, ~p"/asystent")
    assert [%{id: asked_id}] = Assistant.list_conversations!(scope: scope, page: false)
    restore.(asked_id)

    assert [conversation] = Assistant.list_conversations!(scope: scope, page: false)
    assert %{"type" => "sales_invoice", "id" => subject_id} = conversation.subject
    assert subject_id == invoice.id

    assert has_element?(
             assistant,
             "#firmowid-assistant[data-conversation-id='#{conversation.id}']"
           )

    # Someone from another organization gets neither the invoice nor the organization.
    conn = build_conn() |> log_in_user(other_admin) |> get(link)
    assert redirected_to(conn) == ~p"/fakturowanie"
    assert get_session(conn, "organization_id") != first_id
  end

  test "a member archived in one organization keeps working in the other",
       %{conn: conn, sable: sable, other_admin: other_admin, second_id: second_id} do
    conn = log_in_user(conn, sable)
    conn = post(conn, ~p"/organizacja/przelacz", %{"organizacja" => second_id})

    member = Enum.find(Core.list_active_members(sable), &(&1.organization_id == second_id))
    Core.archive_member!(member, scope: scope_for(other_admin))

    {:ok, _lv, html} = conn |> recycle() |> live(~p"/zarzadzanie/pracownicy")
    assert html =~ "Ada Pierwsza"
    refute html =~ "Bob Drugi"
  end

  test "an organization without a billing plan is listed as unavailable and cannot be selected",
       %{conn: conn, sable: sable, first_id: first_id} do
    organization = Core.get_organization!(first_id, authorize?: false)

    Core.update_organization_billing_plan!(organization, %{billing_plan: :no_plan}, authorize?: false)

    conn = log_in_user(conn, sable)

    {:ok, lv, _html} = live(conn, ~p"/zarzadzanie/pracownicy")
    assert has_element?(lv, "#unavailable-organization-#{first_id}")
    refute has_element?(lv, "#switch-organization-#{first_id}")

    conn = post(conn, ~p"/organizacja/przelacz", %{"organizacja" => first_id})
    assert get_session(conn, "organization_id") != first_id
  end

  test "an existing account joins another organization with an invitation code", %{conn: conn} do
    user = admin_fixture()
    other_admin = admin_fixture()
    second_id = other_admin.member.organization_id
    invite = Core.create_invite!(%{}, scope: scope_for(other_admin))

    conn = log_in_user(conn, user)
    {:ok, lv, _html} = live(conn, ~p"/organizacja?krok=dolacz")

    lv
    |> form("#join_form", %{code: invite.invite_code, name: "Nowe Imię"})
    |> render_submit()

    conn = follow_trigger_action(form(lv, "#switch-organization-form"), conn)
    assert redirected_to(conn) == ~p"/czasosledz"
    assert get_session(conn, "organization_id") == second_id

    assert user |> Core.list_active_members() |> Enum.map(& &1.organization_id) |> Enum.sort() ==
             Enum.sort([user.member.organization_id, second_id])
  end

  test "a role change in another organization does not move the session", %{conn: conn} do
    admin_a = admin_fixture()
    first_id = admin_a.member.organization_id
    user = user_in_org_fixture(first_id)

    admin_b = admin_fixture()
    second_id = admin_b.member.organization_id
    invite = Core.create_invite!(%{}, scope: scope_for(admin_b))
    Core.consume_invite!(invite, %{name: "Ewa"}, tenant: second_id, actor: user)

    conn = conn |> log_in_user(user) |> get(~p"/czasosledz")
    assert get_session(conn, "organization_id") == second_id

    # Updating the membership in the first organization makes it the default one.
    member = Enum.find(Core.list_active_members(user), &(&1.organization_id == first_id))
    Core.update_member_role!(member, %{role: :invoicing}, scope: scope_for(admin_a))

    conn = conn |> recycle() |> get(~p"/czasosledz")
    assert get_session(conn, "organization_id") == second_id
  end

  test "joining an organization the user is already active in explains why", %{
    conn: conn,
    sable: sable,
    other_admin: other_admin
  } do
    invite = Core.create_invite!(%{}, scope: scope_for(other_admin))
    {:ok, lv, _html} = conn |> log_in_user(sable) |> live(~p"/organizacja?krok=dolacz")

    html =
      lv
      |> form("#join_form", %{code: invite.invite_code, name: "Sable Orin"})
      |> render_submit()

    assert html =~ "Należysz już do tej organizacji."
  end

  test "an admin still on a new company's first steps can switch to another company",
       %{conn: conn, sable: sable, first_id: first_id} do
    pending =
      Core.create_organization!(
        %{
          nip: unique_nip(),
          name: "Nowa Firma",
          owner_name: "Sable Orin",
          start_onboarding: true
        },
        actor: Core.load_member(sable)
      )

    conn =
      conn
      |> log_in_user(sable)
      |> Plug.Test.init_test_session(%{"organization_id" => pending.id})

    assert {:error, {:redirect, %{to: "/organizacja?krok=firma"}}} = live(conn, ~p"/fakturowanie")

    conn = post(conn, ~p"/organizacja/przelacz", %{"organizacja" => first_id})
    assert redirected_to(conn) == ~p"/fakturowanie"
    assert get_session(conn, "organization_id") == first_id
  end

  test "signing in lands in the active organization, and the expired one cannot be selected",
       %{conn: conn} do
    # The owner joins the expired organization last, so its membership is the
    # most recently updated one: the sign-in must still pick the active one.
    owner = admin_fixture(%{name: "Dana Właściciel"})
    active_id = owner.member.organization_id
    user_in_org_fixture(active_id, %{name: "Ada Aktywna"})

    expired_admin = admin_fixture()
    expired_id = expired_admin.member.organization_id
    user_in_org_fixture(expired_id, %{name: "Bob Wygasły"})

    invite =
      Core.create_invite!(%{role: :admin},
        scope: scope_for(expired_admin)
      )

    Core.consume_invite!(invite, %{name: "Dana Właściciel"}, tenant: expired_id, actor: owner)

    organization = Core.get_organization!(expired_id, authorize?: false)

    Core.update_organization_billing_plan!(organization, %{billing_plan: :no_plan}, authorize?: false)

    conn = sign_in(conn, owner)
    assert redirected_to(conn) == ~p"/fakturowanie"
    assert get_session(conn, "organization_id") == active_id

    {:ok, lv, html} = conn |> recycle() |> live(~p"/zarzadzanie/pracownicy")
    assert html =~ "Ada Aktywna"
    refute html =~ "Bob Wygasły"
    assert has_element?(lv, "#unavailable-organization-#{expired_id}")

    conn = conn |> recycle() |> post(~p"/organizacja/przelacz", %{"organizacja" => expired_id})

    assert redirected_to(conn) == ~p"/fakturowanie"
    assert get_session(conn, "organization_id") == active_id

    {:ok, _lv, html} = conn |> recycle() |> live(~p"/zarzadzanie/pracownicy")
    assert html =~ "Ada Aktywna"
    refute html =~ "Bob Wygasły"
  end

  defp sign_in(conn, user) do
    {:ok, lv, _html} = live(conn, ~p"/zaloguj-haslem")

    lv
    |> form("#login_form",
      user: %{email: user.email, password: valid_user_password()}
    )
    |> submit_form(conn)
  end

  defp scope_for(admin), do: %Scope{actor: admin, tenant: admin.member.organization_id}
end
