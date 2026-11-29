defmodule FirmowidWeb.Settings.Controllers.StripeAppTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures

  alias Firmowid.Invoicing
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Scope
  alias FirmowidWeb.Settings.Controllers.StripeApp

  setup %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    InvoicingFixtures.connect_ksef!(organization_id)

    %{conn: log_in_user(conn, admin), admin: Scope.new!(admin, organization_id)}
  end

  test "an installation started for another company connects nothing", %{conn: conn, admin: admin} do
    other_admin = admin_fixture()
    other = Scope.new!(other_admin, other_admin.member.organization_id)

    conn =
      get(
        conn,
        ~p"/ustawienia/integracje/stripe/polacz?code=ac_123&state=#{StripeApp.state(other)}"
      )

    assert redirected_to(conn) == ~p"/ustawienia/integracje/stripe"
    assert nil == Invoicing.get_stripe_connection!(scope: admin)
  end
end
