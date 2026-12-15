defmodule FirmowidWeb.Analysis.Views.DashboardAccessTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  # The dashboard aggregates invoices and transactions, so it opens only to
  # roles that may read them: invoicing and above (see Dashboard.mount/3).
  for role <- [:employee, :sales_invoicing] do
    test "a #{role} member is redirected away from the analysis", %{conn: conn} do
      admin = admin_fixture()
      member = user_in_org_fixture(admin.member.organization_id, %{role: unquote(role)})

      assert {:error, {:redirect, %{to: "/"}}} =
               conn |> log_in_user(member) |> live(~p"/analiza")
    end
  end

  for role <- [:invoicing, :accountant, :admin] do
    test "a #{role} member opens the analysis", %{conn: conn} do
      admin = admin_fixture()
      member = user_in_org_fixture(admin.member.organization_id, %{role: unquote(role)})

      assert {:ok, _view, _html} = conn |> log_in_user(member) |> live(~p"/analiza")
    end
  end
end
