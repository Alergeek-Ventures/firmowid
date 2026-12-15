defmodule Firmowid.Core.User.RecentSignInDestroyTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  alias Firmowid.Core

  # A personal API key signs in as its User (see
  # FirmowidWeb.Infrastructure.Plugs.ApiKeyAuthentication): the member is loaded
  # and the key put in metadata, but no session token claims ride along, so the
  # RecentSignIn policy on User.destroy must refuse account deletion. The same
  # holder freshly signed in (with_session_claims/1) is allowed.
  test "an API-key actor cannot destroy the account, a freshly signed-in holder can" do
    organization_id = admin_fixture().member.organization_id
    user = user_in_org_fixture(organization_id)
    key = Core.create_api_key!(%{name: "Skrypt"}, actor: user, tenant: organization_id)

    api_key_actor =
      user.id
      |> Core.get_user!(authorize?: false)
      |> Core.load_member(organization_id)
      |> Ash.Resource.set_metadata(%{using_api_key?: true, api_key: key})

    refute Map.has_key?(api_key_actor.__metadata__, :token_claims)

    assert {:error, %Ash.Error.Forbidden.Policy{}} = Core.destroy_user(user, actor: api_key_actor)
    assert {:ok, _} = Core.get_user(user.id, authorize?: false)

    assert :ok = Core.destroy_user(user, actor: with_session_claims(user))
  end
end
