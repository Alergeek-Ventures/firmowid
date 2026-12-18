defmodule FirmowidWeb.Onboarding.Views.TeamTest do
  @moduledoc "Joining a team in the sign-up flow: the code, the login that follows and the use of the code."

  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  alias Firmowid.Core
  alias Firmowid.Test.Support.AuthEmailHelpers
  alias FirmowidWeb.Onboarding.Navigation
  alias FirmowidWeb.Onboarding.Utilities.SignInLink

  @moduletag capture_log: true

  setup :set_swoosh_global

  setup do
    admin = admin_fixture()
    tenant = admin.member.organization_id

    invite =
      Core.create_invite!(%{issued_by_id: admin.id, role: :admin}, actor: admin, tenant: tenant)

    %{admin: admin, tenant: tenant, invite: invite}
  end

  defp type_code(view, code), do: view |> form("#team-form", %{code: code}) |> render_change()

  test "a wrong, used or expired code is an error and nothing can be joined", %{invite: invite} do
    {:ok, view, _html} = live(build_conn(), "/rejestracja/zespol")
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

  test "a right code without a login leads to the login, which joins them with the role of the invitation",
       %{invite: invite, tenant: tenant} do
    {:ok, view, _html} = live(build_conn(), "/rejestracja/zespol")
    type_code(view, invite.invite_code)
    assert has_element?(view, "#team-notice[data-kind=success]")

    view |> form("#team-form", %{code: invite.invite_code}) |> render_submit()
    {path, _flash} = assert_redirect(view)
    assert path =~ "/rejestracja/zespol/logowanie"
    # Not used up by asking to log in.
    assert {:ok, [_still_there]} =
             Core.read_invite_by_code(%{invite_code: invite.invite_code}, authorize?: false)

    email = "nowy#{System.unique_integer([:positive])}@acme.pl"
    AuthEmailHelpers.drain_sent_emails()
    {:ok, login, _html} = live(build_conn(), path)

    # The screen of the login is a choice of three ways; the e-mail has a screen of its own.
    assert has_element?(login, "#send-link")
    assert has_element?(login, "#google")
    assert has_element?(login, "#password")
    refute has_element?(login, "#team-email-form")

    login |> element("#send-link") |> render_click()
    assert_patch(login)
    refute has_element?(login, "#google")
    refute has_element?(login, "#password")
    assert has_element?(login, "#team-login-back")

    login |> form("#team-email-form", %{email: email}) |> render_submit()
    assert_patch(login)

    assert_email_sent(fn mail -> send(self(), {:mail, mail}) end)
    assert_received {:mail, %{text_body: body}}
    [link_token] = Regex.run(~r{/rejestracja/zespol/wejdz/(\S+)}, body, capture: :all_but_first)
    {:ok, %{"email" => ^email, "code" => otp}} = SignInLink.verify(link_token)

    # The screen of the code, as the visitor reaches it from the login, and a wrong code on it.
    assert has_element?(login, "#team-login-back")
    assert has_element?(login, "#code-form")

    assert {:error, {:live_redirect, %{to: "/rejestracja/zespol/logowanie" <> _}}} =
             live(build_conn(), Navigation.team_sent_path(invite.invite_code))

    # The button of the mail opens the screen of the code, with the code in it.
    {:ok, page, _html} = live(build_conn(), "/rejestracja/zespol/wejdz/#{link_token}")
    assert has_element?(page, "#code-form-input[value='#{otp}']")

    wrong =
      post(build_conn(), ~p"/auth/user/otp/sign_in", %{
        "user" => %{"email" => email, "otp" => "IIIIII"},
        "onboarding_link" => SignInLink.team_token(email, invite.invite_code)
      })

    assert redirected_to(wrong) =~ "blad=kod"

    %{"t" => binding} =
      wrong |> redirected_to() |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

    assert {:ok, %{"email" => ^email, "join_code" => join_code}} = SignInLink.binding(binding)
    assert join_code == invite.invite_code

    # The wrong code is told on its screen and stays in the cells, with no state of the visitor's.
    {:ok, told, _html} = live(recycle(wrong), redirected_to(wrong))
    assert has_element?(told, "#code-notice[data-kind=error]")
    assert has_element?(told, "#code-form-input[value=IIIIII]")

    assert {:ok, [_still_there]} =
             Core.read_invite_by_code(%{invite_code: invite.invite_code}, authorize?: false)

    conn =
      post(build_conn(), ~p"/auth/user/otp/sign_in", %{
        "user" => %{"email" => email, "otp" => otp},
        "onboarding_link" => SignInLink.team_token(email, invite.invite_code)
      })

    user = Core.get_user_by_email!(email, authorize?: false)

    assert [member] =
             user |> Core.list_active_members() |> Enum.filter(&(&1.organization_id == tenant))

    assert member.role == :admin
    assert redirected_to(conn) =~ "/"

    assert {:ok, []} =
             Core.read_invite_by_code(%{invite_code: invite.invite_code}, authorize?: false)
  end

  test "someone signed in joins at once and enters the app", %{invite: invite, tenant: tenant} do
    user = user_fixture()
    conn = log_in_user(build_conn(), user)

    {:ok, view, _html} = live(conn, "/rejestracja/zespol?kod=#{invite.invite_code}")
    assert has_element?(view, "#team-notice[data-kind=success]")
    view |> form("#team-form", %{code: invite.invite_code}) |> render_submit()

    assert has_element?(view, "#switch-form input[value='#{tenant}']")

    assert [member] =
             user |> Core.list_active_members() |> Enum.filter(&(&1.organization_id == tenant))

    assert member.role == :admin
  end

  test "a code used up between its screen and the login signs in, joins nothing and says so on the team screen",
       %{invite: invite, tenant: tenant} do
    colleague = user_fixture()
    email = "nowy#{System.unique_integer([:positive])}@acme.pl"
    AuthEmailHelpers.drain_sent_emails()

    {:ok, login, _html} = live(build_conn(), Navigation.team_login_path(invite.invite_code))
    login |> element("#send-link") |> render_click()
    assert_patch(login)
    login |> form("#team-email-form", %{email: email}) |> render_submit()
    assert_patch(login)

    assert_email_sent(fn mail -> send(self(), {:mail, mail}) end)
    assert_received {:mail, %{text_body: body}}
    [link_token] = Regex.run(~r{/rejestracja/zespol/wejdz/(\S+)}, body, capture: :all_but_first)
    {:ok, %{"code" => otp}} = SignInLink.verify(link_token)

    # Someone else joins with the same code while the mail is on its way.
    {:ok, view, _html} =
      live(log_in_user(build_conn(), colleague), "/rejestracja/zespol?kod=#{invite.invite_code}")

    view |> form("#team-form", %{code: invite.invite_code}) |> render_submit()
    assert has_element?(view, "#switch-form input[value='#{tenant}']")

    # The button of the mail now leads to the team screen, which says the code is gone.
    team_path = "/rejestracja/zespol?" <> URI.encode_query(kod: invite.invite_code)

    assert {:error, {:live_redirect, %{to: ^team_path}}} =
             live(build_conn(), "/rejestracja/zespol/wejdz/#{link_token}")

    # So do Google and the password, chosen on a screen opened before.
    for path <- ~w(/rejestracja/zespol/google /rejestracja/zespol/haslem),
        do: assert(redirected_to(post(build_conn(), path, %{"kod" => invite.invite_code})) == team_path)

    {:ok, team, _html} = live(build_conn(), team_path)
    assert render(team) =~ "Ten kod jest nieprawidłowy albo wygasł."

    conn =
      post(build_conn(), ~p"/auth/user/otp/sign_in", %{
        "user" => %{"email" => email, "otp" => otp},
        "onboarding_link" => SignInLink.team_token(email, invite.invite_code)
      })

    assert get_session(conn, :user_token)
    assert redirected_to(conn) == "/rejestracja/zespol"

    assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
             "Ten kod jest nieprawidłowy albo wygasł. Poproś pracodawcę o nowe zaproszenie."

    user = Core.get_user_by_email!(email, authorize?: false)

    assert user |> Core.list_active_members() |> Enum.filter(&(&1.organization_id == tenant)) ==
             []
  end

  test "the screen of the code survives a reload, with the address it was sent to", %{
    invite: invite
  } do
    email = "nowy#{System.unique_integer([:positive])}@acme.pl"
    {:ok, login, _html} = live(build_conn(), Navigation.team_login_path(invite.invite_code))
    login |> element("#send-link") |> render_click()
    assert_patch(login)
    login |> form("#team-email-form", %{email: email}) |> render_submit()
    path = assert_patch(login)
    assert path =~ "t="

    # A fresh page load of the same address, as after a reload in the browser that holds no draft.
    {:ok, reloaded, _html} = live(build_conn(), path)
    assert has_element?(reloaded, "#code-form")
    assert has_element?(reloaded, "#code-form input[name='user[email]'][value='#{email}']")
  end
end
