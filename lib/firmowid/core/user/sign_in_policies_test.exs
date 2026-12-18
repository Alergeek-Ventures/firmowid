defmodule Firmowid.Core.User.SignInPoliciesTest do
  @moduledoc """
  Token-minting and account-takeover sign-in actions stay closed to ordinary
  actors (another user, an organization admin and a superuser alike) when they
  run outside the private ash_authentication interaction.
  """

  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  alias Ash.Error.Forbidden
  alias AshAuthentication.Jwt
  alias Firmowid.Core
  alias Firmowid.Core.Token
  alias Firmowid.Core.User

  setup do
    admin = admin_fixture()
    victim = user_in_org_fixture(admin.member.organization_id)
    other = user_fixture()
    superuser = Ash.Seed.update!(user_fixture(), %{system_role: :superuser})

    actors = [
      anonymous: nil,
      other: Core.load_member(other),
      admin: Core.load_member(admin),
      superuser: Core.load_member(superuser)
    ]

    %{victim: victim, actors: actors}
  end

  test "remember_browser is forbidden for ordinary actors without the ash_authentication context",
       %{victim: victim, actors: actors} do
    token_jtis_before = victim_remember_me_token_jtis(victim)

    for {label, actor} <- actors do
      assert {:error, %Forbidden{}} = User.remember_browser(victim.id, actor: actor),
             "expected remember_browser to be forbidden for the #{label} actor"
    end

    assert victim_remember_me_token_jtis(victim) == token_jtis_before
    assert_victim_unchanged(victim)
  end

  test "sign_in_with_remember_me is forbidden for ordinary actors with the victim's own token",
       %{victim: victim, actors: actors} do
    {:ok, token, _claims} =
      Jwt.token_for_user(victim, %{"purpose" => "remember_me"}, purpose: :remember_me)

    for {label, actor} <- actors do
      assert {:error, %Forbidden{}} = User.sign_in_with_remember_me(%{token: token}, actor: actor),
             "expected sign_in_with_remember_me to be forbidden for the #{label} actor"
    end

    assert_victim_unchanged(victim)
  end

  test "claim_unconfirmed is forbidden for ordinary actors without the ash_authentication context",
       %{victim: victim, actors: actors} do
    for {label, actor} <- actors do
      assert {:error, %Forbidden{}} = User.claim_unconfirmed(victim, actor: actor),
             "expected claim_unconfirmed to be forbidden for the #{label} actor"
    end

    assert_victim_unchanged(victim)
  end

  test "sign_in_with_otp is forbidden for ordinary actors without the ash_authentication context",
       %{victim: victim, actors: actors} do
    for {label, actor} <- actors do
      assert {:error, %Forbidden{}} =
               User.sign_in_with_otp(to_string(victim.email), "IIIIII", actor: actor),
             "expected sign_in_with_otp to be forbidden for the #{label} actor"
    end

    assert_victim_unchanged(victim)
  end

  defp victim_remember_me_token_jtis(victim) do
    subject = AshAuthentication.user_to_subject(victim)

    [authorize?: false]
    |> Token.read!()
    |> Enum.filter(&(&1.subject == subject and &1.purpose == "remember_me"))
    |> Enum.map(& &1.jti)
    |> Enum.sort()
  end

  # The error tuples above carry no record, so no remember_me token metadata can
  # leak from them; the victim's credentials must be exactly as before.
  defp assert_victim_unchanged(victim) do
    reloaded = Core.get_user!(victim.id, authorize?: false)

    assert reloaded.hashed_password == victim.hashed_password
    assert reloaded.confirmed_at == victim.confirmed_at
  end
end
