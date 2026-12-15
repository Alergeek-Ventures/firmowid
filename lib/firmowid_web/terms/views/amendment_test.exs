defmodule FirmowidWeb.Terms.Views.AmendmentTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Core
  alias Firmowid.Core.Terms

  test "from the effective day a member is held on the amendment page, also from a plain controller route, until they switch to an accepted organization" do
    pin_terms_today(Terms.effective_on())

    # This user owns an organization that accepted the current texts at registration.
    user = admin_fixture()
    accepted_id = user.member.organization_id

    # The other organization predates the current texts: its owner never accepted them.
    other_owner = without_terms_acceptance(admin_fixture())
    suspended_id = other_owner.member.organization_id
    Core.join_organization!(user.id, suspended_id, :employee, nil)

    in_suspended = fn ->
      build_conn()
      |> log_in_user(user)
      |> Plug.Test.init_test_session(%{"organization_id" => suspended_id})
    end

    assert {:error, {:redirect, %{to: "/zmiana-regulaminu"}}} =
             live(in_suspended.(), ~p"/skrzynka")

    conn = get(in_suspended.(), ~p"/abonament/powrot")
    assert redirected_to(conn) == ~p"/zmiana-regulaminu"

    conn = post(in_suspended.(), ~p"/organizacja/przelacz", %{"organizacja" => accepted_id})
    assert redirected_to(conn) == ~p"/fakturowanie"

    assert {:ok, _view, _html} = conn |> recycle() |> live(~p"/skrzynka")
  end
end
