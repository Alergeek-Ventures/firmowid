defmodule FirmowidWeb.Infrastructure.Hooks.RequireOrganizationTest do
  @moduledoc false
  # The terms' test moves today for the whole application.
  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Assistant
  alias Firmowid.Core
  alias Firmowid.Core.Terms
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.Scope
  alias FirmowidWeb.Organization.Utilities.Navigation, as: OrganizationNavigation

  test "an archived member is sent to onboarding on protected live routes", %{conn: conn} do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id, %{role: :employee})

    Core.archive_member!(employee.member, scope: scope_for(admin))

    conn = log_in_user(conn, employee)

    assert {:error, {:redirect, %{to: to}}} = live(conn, ~p"/czasosledz")
    assert to == OrganizationNavigation.onboarding_path()
  end

  test "an archived member is sent to onboarding on protected controller routes", %{conn: conn} do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id, %{role: :employee})

    Core.archive_member!(employee.member, scope: scope_for(admin))

    conn =
      conn
      |> log_in_user(employee)
      |> get(~p"/czasosledz/projekty/csv")

    assert redirected_to(conn) == OrganizationNavigation.onboarding_path()
  end

  # The first render takes the member its request has loaded; what connects later must not.
  test "a role changed or taken away after a page rendered counts when it connects", %{conn: conn} do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id, %{role: :accountant})
    conn = log_in_user(conn, employee)

    page = get(conn, ~p"/analiza")
    assert html_response(page, 200)

    member =
      Core.update_member_role!(employee.member, %{role: :employee}, scope: scope_for(admin))

    assert {:error, {:redirect, %{to: "/"}}} = live(page)

    page = get(conn, ~p"/czasosledz")
    assert html_response(page, 200)
    Core.archive_member!(member, scope: scope_for(admin))
    assert {:error, {:redirect, %{to: to}}} = live(page)
    assert to == OrganizationNavigation.onboarding_path()
  end

  test "an account without a member is sent to onboarding", %{conn: conn} do
    user = Core.register_with_password!(valid_user_attributes(), authorize?: false, actor: %{})

    conn = log_in_user(conn, user)

    assert {:error, {:redirect, %{to: to}}} = live(conn, ~p"/czasosledz")
    assert to == OrganizationNavigation.onboarding_path()
  end

  test "an admin cannot open another organization's employee", %{conn: conn} do
    admin = admin_fixture()
    other_employee = user_in_org_fixture(admin_fixture().member.organization_id)

    conn = log_in_user(conn, admin)

    assert {:error, {:live_redirect, %{to: "/zarzadzanie/pracownicy" <> _}}} =
             live(conn, ~p"/zarzadzanie/pracownicy/#{other_employee.id}")
  end

  test "an archived member joining another organization by invitation works in it", %{conn: conn} do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id)
    Core.archive_member!(employee.member, scope: scope_for(admin))

    other_admin = admin_fixture()
    invite = Core.create_invite!(%{}, scope: scope_for(other_admin))

    conn = log_in_user(conn, employee)
    {:ok, lv, _html} = live(conn, OrganizationNavigation.onboarding_path(:dolacz))

    lv
    |> form("#join_form", %{code: invite.invite_code, name: "Sable Orin"})
    |> render_submit()

    assert redirected_to(follow_trigger_action(form(lv, "#switch-organization-form"), conn)) ==
             ~p"/czasosledz"

    assert Core.load_member(employee).member.organization_id == other_admin.member.organization_id
    assert {:ok, _lv, _html} = conn |> log_in_user(employee) |> live(~p"/czasosledz")
  end

  describe "a page opened before the legal texts take effect" do
    setup do
      pin_terms_today(Date.add(Terms.effective_on(), -1))
    end

    test "is held on the amendment page at its next event or patch, which does nothing else", %{
      conn: conn
    } do
      owner = without_terms_acceptance(admin_fixture())
      %{draft: draft, path: path, scope: scope} = open_draft(owner)
      conn = log_in_user(conn, owner)

      open = fn ->
        pin_terms_today(Date.add(Terms.effective_on(), -1))
        {:ok, page, _html} = live(conn, path)
        pin_terms_today(Terms.effective_on())
        page
      end

      # An event of the page.
      open.() |> pick_buyer() |> render_click() |> assert_held()

      # An event of a component inside it.
      open.() |> form("#party-search", %{q: "Acme"}) |> render_submit() |> assert_held()

      assert %{counterparty_id: nil} = Invoicing.get_wizard_state!(draft.id, scope: scope)

      # A question to the assistant, a LiveView of its own.
      assistant = find_live_child(open.(), "floating-assistant-#{scope.tenant}")

      assert_held(
        render_submit(assistant, "send", %{
          "message" => "Ile mam faktur?",
          "conversation_id" => "new"
        })
      )

      assert [] == Assistant.list_conversations!(scope: scope, page: false)

      # A link within the page.
      assert_held(render_patch(open.(), path))
    end

    test "keeps working when the owner accepts them in another tab, and for a superuser", %{
      conn: conn
    } do
      owner = without_terms_acceptance(admin_fixture())

      superuser =
        Ash.Seed.update!(without_terms_acceptance(admin_fixture()), %{system_role: :superuser})

      for {user, accepts?} <- [{owner, true}, {superuser, false}] do
        pin_terms_today(Date.add(Terms.effective_on(), -1))
        %{draft: draft, path: path, scope: scope} = open_draft(user)
        {:ok, page, _html} = conn |> log_in_user(user) |> live(path)

        if accepts?,
          do: Core.decide_terms!(:accepted, "203.0.113.7", "FirmowidTest/1.0", scope: scope)

        pin_terms_today(Terms.effective_on())

        assert render_patch(page, path)
        page |> pick_buyer() |> render_click()

        assert %{counterparty_id: id} = Invoicing.get_wizard_state!(draft.id, scope: scope)
        assert id
      end
    end
  end

  defp assert_held(result), do: assert({:error, {:redirect, %{to: "/zmiana-regulaminu"}}} = result)

  # The first step of the invoice wizard, with one counterparty to pick as the buyer.
  defp open_draft(user) do
    user = Core.load_member(user, user.member.organization_id)
    scope = scope_for(user)

    Ash.Seed.seed!(
      Counterparty,
      %{
        organization_id: scope.tenant,
        type: :company,
        country: "PL",
        tax_id: "1234563218",
        full_name: "Acme Sp. z o.o.",
        display_name: "Acme Sp. z o.o.",
        address: "ul. Szkolna 5, 00-005 Przykładowo"
      },
      tenant: scope.tenant
    )

    draft = WizardState.create!(%{organization_id: scope.tenant}, scope: scope)

    %{draft: draft, path: ~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1", scope: scope}
  end

  defp pick_buyer(page), do: element(page, "#party-results button[phx-value-counterparty_id]")

  defp scope_for(admin), do: %Scope{actor: admin, tenant: admin.member.organization_id}
end
