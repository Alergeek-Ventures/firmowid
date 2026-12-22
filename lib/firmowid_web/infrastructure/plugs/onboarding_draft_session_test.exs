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

    same = anonymous |> recycle() |> log_in_user(owner) |> get("/rejestracja/start")
    foreign = anonymous |> recycle() |> log_in_user(other) |> get("/rejestracja/start")

    assert get_session(same, "onboarding_draft_token") == token
    assert get_session(foreign, "onboarding_draft_token") != token
  end

  test "a draft nobody owns becomes the signed-in account's, unless it has one, and never another's",
       %{conn: conn} do
    owner = admin_fixture()
    other = admin_fixture()
    busy = admin_fixture()
    OnboardingFixtures.onboarding_draft!(%{user_id: busy.id})

    anonymous = get(conn, "/rejestracja")
    token = get_session(anonymous, "onboarding_draft_token")
    draft = OnboardingFixtures.onboarding_draft!(%{token: token, nip: "1234567890"})

    anonymous |> recycle() |> log_in_user(busy) |> get("/rejestracja/start")
    assert {:ok, %{user_id: nil}} = Core.get_onboarding_draft(token)

    anonymous |> recycle() |> log_in_user(owner) |> get("/rejestracja/start")
    anonymous |> recycle() |> log_in_user(other) |> get("/rejestracja/start")
    assert {:ok, %{user_id: user_id}} = Core.get_onboarding_draft(token)
    assert user_id == owner.id

    # In another browser, without the cookie, the account finds it again.
    elsewhere = build_conn() |> log_in_user(owner) |> get("/rejestracja/start")

    assert {:ok, %{id: id}} =
             Core.get_onboarding_draft(get_session(elsewhere, "onboarding_draft_token"))

    assert id == draft.id
  end

  test "two requests of one account can both claim a draft, and another account cannot after them" do
    owner = admin_fixture()
    draft = OnboardingFixtures.onboarding_draft!()

    # All three hold the draft as it was read before anyone claimed it.
    assert {:ok, _claimed} = Core.claim_onboarding_draft(draft, actor: owner)
    assert {:ok, %{user_id: user_id}} = Core.claim_onboarding_draft(draft, actor: owner)
    assert user_id == owner.id
    assert {:error, _refused} = Core.claim_onboarding_draft(draft, actor: admin_fixture())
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

    returning = conn |> log_in_user(owner) |> get("/rejestracja/start")
    stranger = build_conn() |> log_in_user(other) |> get("/rejestracja/start")

    assert {:ok, %{id: id}} =
             Core.get_onboarding_draft(get_session(returning, "onboarding_draft_token"))

    assert id == draft.id
    assert {:ok, nil} = Core.get_onboarding_draft(get_session(stranger, "onboarding_draft_token"))
  end
end
