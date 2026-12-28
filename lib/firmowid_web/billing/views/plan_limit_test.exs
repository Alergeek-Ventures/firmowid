defmodule FirmowidWeb.Billing.Views.PlanLimitTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Core
  alias Firmowid.Repo

  test "from the decision day an admin is held on the choice until they submit one; an employee works on",
       %{conn: conn} do
    admin = admin_fixture()
    org_id = admin.member.organization_id
    kept_employee = employee(org_id, ~U[2026-01-02 10:00:00Z])
    dropped_employee = employee(org_id, ~U[2026-01-03 10:00:00Z])
    kept_account = synced_account(org_id, "Older Bank", ~U[2026-01-01 10:00:00Z])
    dropped_account = synced_account(org_id, "Newer Bank", ~U[2026-01-02 10:00:00Z])

    org_id
    |> Core.get_organization!(authorize?: false)
    |> Ash.Seed.update!(%{plan_limit_decision_on: Date.add(Date.utc_today(), -1)})

    assert {:ok, _view, _html} = conn |> log_in_user(kept_employee) |> live(~p"/czasosledz")

    conn = log_in_user(conn, admin)
    assert {:error, {:redirect, %{to: "/limit-planu"}}} = live(conn, ~p"/fakturowanie")

    {:ok, view, _html} = live(conn, ~p"/limit-planu")
    assert has_element?(view, "#plan-limit-bank_institutions label", "Older Bank")
    assert has_element?(view, "#plan-limit-bank_institutions label", "Newer Bank")
    assert has_element?(view, "#plan-limit-upgrade button")

    # The oldest that fit the plan are ticked to start with.
    view |> form("#plan-limit-form") |> render_submit()
    assert_redirect(view, "/fakturowanie")

    assert Repo.reload!(dropped_employee.member).archived_at
    refute Repo.reload!(kept_employee.member).archived_at
    assert Repo.reload!(dropped_account).suspended_by_plan_at
    refute Repo.reload!(kept_account).suspended_by_plan_at

    assert {:ok, _view, _html} = live(conn, ~p"/skrzynka")
  end

  test "a plan that changed after the page opened switches nothing off and sends the admin back to the choice",
       %{conn: conn} do
    admin = admin_fixture()
    org_id = admin.member.organization_id
    employee = employee(org_id, ~U[2026-01-02 10:00:00Z])
    other_employee = employee(org_id, ~U[2026-01-03 10:00:00Z])

    organization = Core.get_organization!(org_id, authorize?: false)
    Ash.Seed.update!(organization, %{plan_limit_decision_on: Date.add(Date.utc_today(), -1)})

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/limit-planu")

    # An upgrade paid in another tab after the page was opened.
    Ash.Seed.update!(organization, %{billing_plan: :firma})

    result = view |> form("#plan-limit-form") |> render_submit()
    assert {:error, {:live_redirect, %{to: "/limit-planu"}}} = result
    {:ok, _view, html} = follow_redirect(result, conn)

    assert html =~
             Gettext.gettext(
               Firmowid.Gettext,
               "Your plan has changed. Check what stays switched on again."
             )

    refute Repo.reload!(employee.member).archived_at
    refute Repo.reload!(other_employee.member).archived_at
    assert Repo.reload!(organization).plan_limit_decision_on
  end

  test "people the page did not show stay switched on: saving sends the admin back to the choice",
       %{conn: conn} do
    admin = admin_fixture()
    org_id = admin.member.organization_id
    employee = employee(org_id, ~U[2026-01-02 10:00:00Z])
    other_employee = employee(org_id, ~U[2026-01-03 10:00:00Z])
    accountant = employee(org_id, ~U[2026-01-04 10:00:00Z])
    Ash.Seed.update!(accountant.member, %{role: :accountant})

    organization = Core.get_organization!(org_id, authorize?: false)
    Ash.Seed.update!(organization, %{plan_limit_decision_on: Date.add(Date.utc_today(), -1)})

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/limit-planu")
    refute has_element?(view, member_checkbox(accountant))

    # Meanwhile the accountant gets a role that takes a seat and a new person joins.
    accountant.member |> Repo.reload!() |> Ash.Seed.update!(%{role: :employee})
    newcomer = employee(org_id, ~U[2026-01-05 10:00:00Z])

    result = view |> form("#plan-limit-form") |> render_submit()
    assert {:error, {:live_redirect, %{to: "/limit-planu"}}} = result
    {:ok, view, html} = follow_redirect(result, conn)

    assert html =~
             Gettext.gettext(
               Firmowid.Gettext,
               "The list has changed. Check what stays switched on again."
             )

    for user <- [employee, other_employee, accountant, newcomer] do
      refute Repo.reload!(user.member).archived_at
      assert has_element?(view, member_checkbox(user))
    end

    # The choice made on the current list is saved.
    view |> form("#plan-limit-form") |> render_submit()
    assert_redirect(view, "/fakturowanie")
    assert Repo.reload!(newcomer.member).archived_at
  end

  test "a decision that ended after the page opened switches nothing off", %{conn: conn} do
    admin = admin_fixture()
    org_id = admin.member.organization_id
    employee = employee(org_id, ~U[2026-01-02 10:00:00Z])
    other_employee = employee(org_id, ~U[2026-01-03 10:00:00Z])

    organization = Core.get_organization!(org_id, authorize?: false)
    Ash.Seed.update!(organization, %{plan_limit_decision_on: Date.add(Date.utc_today(), -1)})

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/limit-planu")

    # The same plan was meanwhile granted by hand, so its limits are not enforced.
    organization |> Repo.reload!() |> Ash.Seed.update!(%{plan_limit_decision_on: nil})

    view |> form("#plan-limit-form") |> render_submit()
    assert_redirect(view, "/fakturowanie")

    refute Repo.reload!(employee.member).archived_at
    refute Repo.reload!(other_employee.member).archived_at
  end

  defp member_checkbox(user), do: "#plan-limit-users input[value='#{user.member.id}']"

  defp employee(org_id, joined_at) do
    user = user_in_org_fixture(org_id)
    %{user | member: Ash.Seed.update!(user.member, %{inserted_at: joined_at})}
  end

  defp synced_account(org_id, bank, connected_at) do
    bank_account_fixture_for_organization!(org_id, %{
      gocardless_id: Ash.UUID.generate(),
      institution_id: bank,
      institution_name: bank,
      inserted_at: connected_at
    })
  end
end
