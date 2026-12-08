defmodule Firmowid.Core.OauthRefreshToken.ExpungeTest do
  @moduledoc """
  Checks that expunging refresh tokens never waits for a row lock: a token another
  transaction holds locked stays for the next run, so the expunger cannot join the
  lock order of a connection ending (see `Firmowid.Core`).
  """

  # The race needs independent connections; sandboxed async tests can exhaust the pool.
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.LockRace

  alias AshAuthentication.Oauth2Server.RefreshTokenResource
  alias AshAuthentication.Oauth2Server.Register
  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.Core
  alias Firmowid.Core.OauthRefreshToken
  alias Firmowid.Oauth2Server
  alias Firmowid.Repo

  require Ash.Query

  @auth_context %{private: %{ash_authentication?: true}}
  @redirect_uri "https://example.com/oauth/callback"

  test "expunging skips a token another transaction holds locked and removes it next run" do
    %{user: user, locked: locked, unlocked: unlocked} = committed_tokens()
    assert Enum.sort(token_ids(user)) == Enum.sort([locked.id, unlocked.id])

    # The other side holds the first token's row lock and has not finished.
    holder =
      paused(["oauth_refresh_tokens", "FOR UPDATE"], fn ->
        Repo.transaction(fn ->
          Repo.query!("SELECT id FROM oauth_refresh_tokens WHERE id = $1 FOR UPDATE", [
            Ecto.UUID.dump!(locked.id)
          ])
        end)
      end)

    assert :ok = independently(fn -> RefreshTokenResource.expunge_expired(OauthRefreshToken) end)
    assert token_ids(user) == [locked.id]

    assert {:ok, _locked} = resume(holder)
    assert :ok = independently(fn -> RefreshTokenResource.expunge_expired(OauthRefreshToken) end)
    assert token_ids(user) == []
  end

  # The tokens another connection must see are written outside the sandbox transaction
  # and removed after the test.
  defp committed_tokens do
    tokens =
      independently(fn ->
        user = admin_fixture(%{plan: :przedsiebiorca})
        client = register_client()

        locked = issue_expired_token(user, client)
        unlocked = issue_expired_token(user, client)

        %{user: user, client: client, locked: locked, unlocked: unlocked}
      end)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        assert {:ok, :ok} =
                 Repo.transaction(fn ->
                   Core.destroy_user_in_transaction(with_session_claims(tokens.user))
                 end)

        Ash.destroy!(tokens.client, context: @auth_context)
      end)
    end)

    tokens
  end

  defp issue_expired_token(user, client) do
    id = Ash.UUIDv7.generate()

    OauthRefreshToken.issue!(
      %{
        id: id,
        chain_id: id,
        token_hash: Ash.UUIDv7.generate(),
        client_id: client.id,
        user_id: user.id,
        scope: "mcp",
        resource_uri: Oauth2Server.resource_url(),
        expires_at: DateTime.shift(DateTime.utc_now(), day: -2)
      },
      context: @auth_context
    )
  end

  defp register_client do
    {:ok, client, _response} =
      Register.register(Oauth2Server, %{
        "client_name" => "Expunge #{System.unique_integer([:positive])}",
        "redirect_uris" => [@redirect_uri],
        "grant_types" => ["authorization_code", "refresh_token"],
        "response_types" => ["code"],
        "token_endpoint_auth_method" => "none"
      })

    client
  end

  defp token_ids(user) do
    independently(fn ->
      OauthRefreshToken
      |> Ash.Query.filter(user_id == ^user.id)
      |> Ash.read!(context: @auth_context)
      |> Enum.map(& &1.id)
    end)
  end
end
