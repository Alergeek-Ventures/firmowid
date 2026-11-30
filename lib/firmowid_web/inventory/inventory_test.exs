defmodule FirmowidWeb.Inventory.InventoryTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Inventory
  alias Firmowid.Scope

  test "admin adds a laptop, issues it once, takes it back and sees its history", %{conn: conn} do
    admin = admin_fixture()
    org_id = admin.member.organization_id
    employee = user_in_org_fixture(org_id, %{role: :employee})
    other = user_in_org_fixture(org_id, %{role: :employee})
    scope = %Scope{actor: admin, tenant: org_id}
    conn = log_in_user(conn, admin)

    {:ok, form, _html} = live(conn, ~p"/zarzadzanie/sprzet/dodaj")

    {:ok, view, _html} =
      form
      |> form("#equipment-form",
        equipment: %{name: "MacBook Pro 14", kind: "laptop", serial_number: "ABC123"}
      )
      |> render_submit()
      |> follow_redirect(conn)

    [laptop] = Inventory.list_equipment!(%{}, scope: scope)

    view |> element("button[phx-click='open_issue']") |> render_click()

    view
    |> form("#issue-equipment-form",
      issue: %{member_id: employee.member.id, issue_note: "z ładowarką"}
    )
    |> render_submit()

    assert render(view) =~ "z ładowarką"
    refute has_element?(view, "button[phx-click='open_issue']")

    # Another admin's stale form cannot issue the same laptop twice.
    assert {:error, _error} =
             Inventory.issue_equipment(%{equipment_id: laptop.id, member_id: other.member.id},
               scope: scope
             )

    view |> element("button[phx-click='open_return']") |> render_click()

    view
    |> form("#return-equipment-form", return: %{return_note: "rysa na klapie"})
    |> render_submit()

    assert render(view) =~ "rysa na klapie"
    assert has_element?(view, "button[phx-click='open_issue']")

    assert [%{returned_on: %Date{}}] =
             Inventory.list_equipment_assignments!(%{equipment_id: laptop.id}, scope: scope)
  end

  test "admin liquidates equipment only after its return is recorded", %{conn: conn} do
    admin = admin_fixture()
    org_id = admin.member.organization_id
    employee = user_in_org_fixture(org_id, %{role: :employee})
    scope = %Scope{actor: admin, tenant: org_id}

    laptop = Inventory.create_equipment!(%{name: "MacBook Pro 14"}, scope: scope)

    assignment =
      Inventory.issue_equipment!(%{equipment_id: laptop.id, member_id: employee.member.id},
        scope: scope
      )

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/zarzadzanie/sprzet/#{laptop.id}")

    view |> element("button[phx-click='open_liquidate']") |> render_click()
    refute has_element?(view, "#liquidate-equipment-form")

    assert {:error, _error} =
             Inventory.liquidate_equipment(laptop, %{liquidated_on: Firmowid.LocalDate.today()}, scope: scope)

    Inventory.return_equipment!(assignment, %{returned_on: Firmowid.LocalDate.today()}, scope: scope)

    {:ok, view, _html} = live(conn, ~p"/zarzadzanie/sprzet/#{laptop.id}")
    view |> element("button[phx-click='open_liquidate']") |> render_click()

    view
    |> form("#liquidate-equipment-form", liquidate: %{liquidation_note: "zgubiony"})
    |> render_submit()

    assert render(view) =~ "zgubiony"
    refute has_element?(view, "button[phx-click='open_issue']")
    assert [] = Inventory.list_equipment!(%{}, scope: scope)
    assert [%{id: id}] = Inventory.list_equipment!(%{status: :liquidated}, scope: scope)
    assert id == laptop.id
  end

  test "an employee sees only the equipment they hold and cannot open the inventory", %{
    conn: conn
  } do
    admin = admin_fixture()
    org_id = admin.member.organization_id
    employee = user_in_org_fixture(org_id, %{role: :employee})
    other = user_in_org_fixture(org_id, %{role: :employee})
    scope = %Scope{actor: admin, tenant: org_id}

    mine = Inventory.create_equipment!(%{name: "ThinkPad T14"}, scope: scope)
    theirs = Inventory.create_equipment!(%{name: "Dell XPS 13"}, scope: scope)

    Inventory.issue_equipment!(%{equipment_id: mine.id, member_id: employee.member.id},
      scope: scope
    )

    Inventory.issue_equipment!(%{equipment_id: theirs.id, member_id: other.member.id},
      scope: scope
    )

    conn = log_in_user(conn, employee)

    assert {:error, {:redirect, _redirect}} = live(conn, ~p"/zarzadzanie/sprzet")

    {:ok, _view, html} = live(conn, ~p"/ustawienia/sprzet")
    assert html =~ "ThinkPad T14"
    refute html =~ "Dell XPS 13"
  end
end
