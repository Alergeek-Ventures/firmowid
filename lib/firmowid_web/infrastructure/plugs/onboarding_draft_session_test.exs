defmodule FirmowidWeb.Infrastructure.Plugs.OnboardingDraftSessionTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures

  alias Firmowid.Core

  test "a draft of another account is not opened by the signed-in one: they get a token of their own",
       %{conn: conn} do
    owner = admin_fixture()
    other = admin_fixture()
    anonymous = get(conn, "/rejestracja")
    token = get_session(anonymous, "onboarding_draft_token")
    Core.start_onboarding_draft!(%{token: token, user_id: owner.id})

    same = anonymous |> recycle() |> log_in_user(owner) |> get("/rejestracja")
    foreign = anonymous |> recycle() |> log_in_user(other) |> get("/rejestracja")

    assert get_session(same, "onboarding_draft_token") == token
    assert get_session(foreign, "onboarding_draft_token") != token
  end
end
