defmodule FirmowidWeb.Onboarding.Hooks.RedirectToNewOnboardingTest do
  @moduledoc "The entries of the old sign-up lead to the new flow."

  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Core

  @moduletag capture_log: true

  # An account that stopped before creating a company.
  defp user_without_company do
    Core.register_with_password!(%{email: unique_user_email(), password: valid_user_password()},
      authorize?: false,
      actor: %{}
    )
  end

  test "the old sign-up page leads to the first screen of the flow" do
    assert {:error, {:redirect, %{to: "/rejestracja"}}} = live(build_conn(), "/zarejestruj")
  end

  test "an account with no company chooses between founding a company and joining a team" do
    conn = log_in_user(build_conn(), user_without_company())
    assert {:error, {:redirect, %{to: "/rejestracja/start"}}} = live(conn, "/organizacja")
  end

  test "an account that has a company adds another one on the old page" do
    conn = log_in_user(build_conn(), admin_fixture())
    assert {:ok, _view, _html} = live(conn, "/organizacja")
  end
end
