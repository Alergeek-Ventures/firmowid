defmodule FirmowidWeb.Invoicing.Views.RoleAccessTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  test "invoicing role can open invoicing hub but cannot start sales invoice creator", %{
    conn: conn
  } do
    admin = admin_fixture()
    invoicing_user = user_in_org_fixture(admin.member.organization_id, %{role: :invoicing})

    conn = log_in_user(conn, invoicing_user)

    assert {:ok, _view, html} = live(conn, ~p"/fakturowanie?filtr=faktury")
    refute html =~ "Wystaw fakturę"

    assert {:error, {:live_redirect, %{to: to}}} = live(conn, ~p"/sprzedazowe")
    assert to == ~p"/fakturowanie"
  end

  test "sales invoicing role issues sales invoices without costs or transactions",
       %{conn: conn} do
    admin = admin_fixture()
    user = user_in_org_fixture(admin.member.organization_id, %{role: :sales_invoicing})
    conn = log_in_user(conn, user)

    # Even the transactions list asked for shows only the sales invoices, without side filters.
    assert {:ok, view, _html} = live(conn, ~p"/fakturowanie?filtr=transakcje")
    assert has_element?(view, "#sales-invoice-link", "Wystaw fakturę")
    refute has_element?(view, "#upload-form")
    refute has_element?(view, "#side-filter")

    assert {:ok, _view, _html} = live(conn, ~p"/skrzynka")
    assert {:ok, _view, _html} = live(conn, ~p"/sprzedazowe")
    assert {:ok, _view, _html} = live(conn, ~p"/zarzadzanie/kontrahenci")

    assert {:ok, _view, _html} = live(conn, ~p"/asystent")
    assert {:error, {:redirect, %{to: "/fakturowanie"}}} = live(conn, ~p"/zarzadzanie/pracownicy")
  end

  test "invoicing role can access timetracker", %{conn: conn} do
    admin = admin_fixture()
    invoicing_user = user_in_org_fixture(admin.member.organization_id, %{role: :invoicing})

    conn = log_in_user(conn, invoicing_user)

    assert {:ok, _view, html} = live(conn, ~p"/czasosledz")
    assert html =~ "Czasośledź"
  end
end
