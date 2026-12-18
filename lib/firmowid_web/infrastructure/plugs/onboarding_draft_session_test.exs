defmodule FirmowidWeb.Infrastructure.Plugs.OnboardingDraftSessionTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures

  alias Firmowid.Core
  alias Firmowid.OnboardingFixtures

  test "a draft of another account is not opened by the signed-in one: they get a token of their own",
       %{conn: conn} do
    owner = admin_fixture()
    other = admin_fixture()
    anonymous = get(conn, "/rejestracja")
    token = get_session(anonymous, "onboarding_draft_token")
    OnboardingFixtures.onboarding_draft!(%{token: token, user_id: owner.id})

    same = anonymous |> recycle() |> log_in_user(owner) |> get("/rejestracja")
    foreign = anonymous |> recycle() |> log_in_user(other) |> get("/rejestracja")

    assert get_session(same, "onboarding_draft_token") == token
    assert get_session(foreign, "onboarding_draft_token") != token
  end

  test "an account gets its own draft back in a browser without its cookie, and only its own",
       %{conn: conn} do
    owner = admin_fixture()
    other = admin_fixture()

    draft =
      OnboardingFixtures.onboarding_draft!(%{
        user_id: owner.id,
        nip: "1234567890",
        last_step: :company
      })

    returning = conn |> log_in_user(owner) |> get("/rejestracja")
    stranger = build_conn() |> log_in_user(other) |> get("/rejestracja")

    assert {:ok, %{id: id}} =
             Core.get_onboarding_draft(get_session(returning, "onboarding_draft_token"))

    assert id == draft.id
    assert {:ok, nil} = Core.get_onboarding_draft(get_session(stranger, "onboarding_draft_token"))
  end
end
