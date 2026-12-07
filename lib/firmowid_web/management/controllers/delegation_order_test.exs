defmodule FirmowidWeb.Management.Controllers.DelegationOrderTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures

  alias Firmowid.Delegations.Delegation

  # Gotenberg is not available in CI, so rendering is stubbed with a fixed PDF body.
  setup do
    config = Application.fetch_env!(:firmowid, :gotenberg)
    Application.put_env(:firmowid, :gotenberg, Keyword.put(config, :plug, {Req.Test, :gotenberg}))
    on_exit(fn -> Application.put_env(:firmowid, :gotenberg, config) end)

    Req.Test.stub(:gotenberg, fn conn ->
      Plug.Conn.send_resp(conn, 200, "%PDF-1.4 order")
    end)

    :ok
  end

  test "downloads the order from an old user-id link", %{conn: conn} do
    admin = admin_fixture(%{plan: :firma})

    employee =
      user_in_org_fixture(admin.member.organization_id, %{
        role: :employee,
        name: "Delegowana Osoba"
      })

    delegation =
      Ash.Seed.seed!(Delegation, %{
        organization_id: admin.member.organization_id,
        member_id: employee.member.id,
        title: "Wyjazd służbowy",
        billing_month: ~D[2026-08-01],
        destination: "Kraków",
        transport_types: [:railway],
        purpose: "Spotkanie z klientem",
        expected_cost: Money.new(:PLN, 100),
        advance_amount: Money.new(:PLN, 0),
        start_date: ~D[2026-08-10],
        end_date: ~D[2026-08-11],
        status: :in_progress,
        reference: "OLD-2026-08-1"
      })

    conn =
      conn
      |> log_in_user(admin)
      |> get(~p"/zarzadzanie/pracownicy/#{employee.id}/delegacje/#{delegation.reference}/pdf")

    assert response(conn, 200) == "%PDF-1.4 order"
    assert get_resp_header(conn, "content-type") == ["application/pdf"]
  end
end
