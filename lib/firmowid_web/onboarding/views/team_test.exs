defmodule FirmowidWeb.Onboarding.Views.TeamTest do
  @moduledoc "Joining a team in the sign-up flow: the code of the invitation, entered after the login, and its use."

  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Core

  @moduletag capture_log: true

  setup do
    admin = admin_fixture()
    tenant = admin.member.organization_id

    invite =
      Core.create_invite!(%{issued_by_id: admin.id, role: :admin}, actor: admin, tenant: tenant)

    %{admin: admin, tenant: tenant, invite: invite}
  end

  defp type_code(view, code), do: view |> form("#team-form", %{code: code}) |> render_change()

  defp signed_in, do: log_in_user(build_conn(), user_fixture())

  test "the invited person logs in the ordinary way first: without an account the step leads to it" do
    assert {:error, {:live_redirect, %{to: "/rejestracja"}}} =
             live(build_conn(), "/rejestracja/zespol")
  end

  test "a wrong, used or expired code is an error and nothing can be joined", %{invite: invite} do
    {:ok, view, _html} = live(signed_in(), "/rejestracja/zespol")
    assert has_element?(view, "#invite-code")
    assert has_element?(view, "#team-form button[disabled]")

    type_code(view, "FRM-0000-00")
    assert has_element?(view, "#team-notice[data-kind=error]")
    assert has_element?(view, "#team-form button[disabled]")

    expired =
      Ash.Seed.update!(invite, %{expires_at: DateTime.shift(DateTime.utc_now(), second: -1)})

    type_code(view, expired.invite_code)
    assert has_element?(view, "#team-notice[data-kind=error]")
  end

  test "someone signed in joins with the code, with the role of the invitation, and enters the app",
       %{invite: invite, tenant: tenant} do
    user = user_fixture()

    {:ok, view, _html} =
      live(log_in_user(build_conn(), user), "/rejestracja/zespol?kod=#{invite.invite_code}")

    assert has_element?(view, "#team-notice[data-kind=success]")
    view |> form("#team-form", %{code: invite.invite_code}) |> render_submit()

    assert has_element?(view, "#switch-form input[value='#{tenant}']")

    assert [member] =
             user |> Core.list_active_members() |> Enum.filter(&(&1.organization_id == tenant))

    assert member.role == :admin

    # The code is used up by the one who joined.
    assert {:ok, []} =
             Core.read_invite_by_code(%{invite_code: invite.invite_code}, authorize?: false)
  end

  test "a code used up by someone else in the meantime joins nothing and says so", %{
    invite: invite,
    tenant: tenant
  } do
    {:ok, view, _html} = live(signed_in(), "/rejestracja/zespol?kod=#{invite.invite_code}")

    # Someone else joins with the same code while this screen is open.
    {:ok, other, _html} =
      live(
        log_in_user(build_conn(), user_fixture()),
        "/rejestracja/zespol?kod=#{invite.invite_code}"
      )

    other |> form("#team-form", %{code: invite.invite_code}) |> render_submit()
    assert has_element?(other, "#switch-form input[value='#{tenant}']")

    view |> form("#team-form", %{code: invite.invite_code}) |> render_submit()
    assert render(view) =~ "Ten kod jest nieprawidłowy albo wygasł."
  end
end
