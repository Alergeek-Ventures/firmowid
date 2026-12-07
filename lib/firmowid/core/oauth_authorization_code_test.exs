defmodule Firmowid.Core.OauthAuthorizationCodeTest do
  @moduledoc """
  Checks that an authorization code is issued only while the person's consent for the
  app covers it, including the race with disconnecting the app.
  """

  # The race needs independent connections; sandboxed async tests can exhaust the pool.
  use FirmowidWeb.ConnCase, async: false

  import Firmowid.AccountsFixtures

  alias Ash.Error.Invalid
  alias AshAuthentication.Oauth2Server.Authorize
  alias AshAuthentication.Oauth2Server.PKCE
  alias AshAuthentication.Oauth2Server.Register
  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.Core
  alias Firmowid.Core.OauthAuthorizationCode
  alias Firmowid.Oauth2Server
  alias Firmowid.Repo

  @auth_context %{private: %{ash_authentication?: true}}
  @redirect_uri "https://example.com/oauth/callback"

  setup do
    admin = admin_fixture(%{plan: :przedsiebiorca})
    user = user_in_org_fixture(admin.member.organization_id)

    %{user: user, organization_id: admin.member.organization_id, client: register_client()}
  end

  test "a consent that covers the scope lets the code be issued", %{
    user: user,
    organization_id: organization_id,
    client: client
  } do
    grant_consent(user, client, "api mcp", organization_id)

    code = issue_code(user, client, "mcp", organization_id)

    assert code.scope == "mcp"
    assert code.organization_id == organization_id
  end

  test "without a consent no code is issued", %{
    user: user,
    organization_id: organization_id,
    client: client
  } do
    assert_raise Invalid, fn -> issue_code(user, client, "mcp", organization_id) end

    assert codes(user) == []
  end

  test "a consent for another organization does not cover the code", %{
    user: user,
    organization_id: organization_id,
    client: client
  } do
    grant_consent(user, client, "mcp", organization_id)

    other_organization_id =
      %{nip: unique_nip(), name: "Druga firma", owner_name: "Druga"}
      |> Core.create_organization!(actor: user)
      |> Map.fetch!(:id)

    assert_raise Invalid, fn ->
      issue_code(user, client, "mcp", other_organization_id)
    end

    assert codes(user) == []
  end

  test "a consent that does not cover the code's scope is not enough", %{
    user: user,
    organization_id: organization_id,
    client: client
  } do
    grant_consent(user, client, "mcp", organization_id)

    assert_raise Invalid, fn -> issue_code(user, client, "api", organization_id) end

    assert codes(user) == []
  end

  test "a disconnect that commits while the code waits for the lock leaves no code" do
    {user, client, organization_id, consent} = committed_connection()
    validated = validated(client, "mcp")
    parent = self()
    pause_consent_destroy()

    disconnect =
      Task.async(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          Process.put(:pause_consent_destroy, true)
          assert :ok = Core.disconnect_connected_app(user, consent)
        end)
      end)

    assert_receive {:consent_destroy_paused, disconnect_pid}, 10_000

    # The issuance blocked on the user row the disconnect holds is what makes the
    # order deterministic: it reads the consent only after the disconnect commits.
    issuance =
      Task.async(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          %{rows: [[backend_pid]]} = Repo.query!("SELECT pg_backend_pid()")
          send(parent, {:issuance_backend, backend_pid})

          assert_raise Invalid, fn ->
            Authorize.issue_code!(Oauth2Server, user, validated, tenant: organization_id)
          end
        end)
      end)

    assert_receive {:issuance_backend, backend_pid}, 10_000
    await_lock(issuance, backend_pid, System.monotonic_time(:millisecond) + 10_000)
    send(disconnect_pid, :continue_disconnect)

    Task.await(disconnect, 10_000)
    Task.await(issuance, 10_000)

    assert codes(user) == []
  end

  @doc """
  Pauses the disconnect with the user row locked, after its consent `DELETE` ran and
  before it commits: Ecto emits the query event once the statement has executed.
  """
  @spec pause_consent_destroy(atom() | [atom()], map(), map(), pid()) :: :ok
  def pause_consent_destroy(_event, _measurements, %{query: query}, parent) do
    if Process.get(:pause_consent_destroy) == true and String.contains?(query, "DELETE") and
         String.contains?(query, "oauth_consents") do
      Process.delete(:pause_consent_destroy)
      send(parent, {:consent_destroy_paused, self()})

      receive do
        :continue_disconnect -> :ok
      after
        10_000 -> raise "consent destroy barrier timed out"
      end
    end

    :ok
  end

  defp pause_consent_destroy do
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:firmowid, :repo, :query],
        &__MODULE__.pause_consent_destroy/4,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler) end)
  end

  # The race needs rows another connection can see, so they are written outside the
  # sandbox transaction and removed after the test.
  defp committed_connection do
    {admin, user, client, consent} =
      independently(fn ->
        admin = admin_fixture(%{plan: :przedsiebiorca})
        user = user_in_org_fixture(admin.member.organization_id)
        client = register_client()
        consent = grant_consent(user, client, "mcp", admin.member.organization_id)

        {admin, user, client, consent}
      end)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        assert {:ok, :ok} =
                 Repo.transaction(fn ->
                   :ok = Core.destroy_user_in_transaction(with_session_claims(user))
                   Core.destroy_user_in_transaction(with_session_claims(admin))
                 end)

        Ash.destroy!(client, context: @auth_context)
      end)
    end)

    {user, client, admin.member.organization_id, consent}
  end

  defp issue_code(user, client, scope, tenant),
    do: Authorize.issue_code!(Oauth2Server, user, validated(client, scope), tenant: tenant)

  defp grant_consent(user, client, scope, tenant),
    do: Authorize.grant_consent!(Oauth2Server, user, client, scope, tenant: tenant)

  defp codes(user), do: OauthAuthorizationCode.list!(%{user_id: user.id}, authorize?: false)

  defp validated(client, scope) do
    verifier = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

    {:ok, validated} =
      Authorize.validate_request(Oauth2Server, %{
        "client_id" => client.id,
        "response_type" => "code",
        "redirect_uri" => @redirect_uri,
        "code_challenge" => PKCE.challenge(verifier),
        "code_challenge_method" => "S256",
        "scope" => scope
      })

    validated
  end

  defp register_client do
    {:ok, client, _response} =
      Register.register(Oauth2Server, %{
        "client_name" => "Consent-required code #{System.unique_integer([:positive])}",
        "redirect_uris" => [@redirect_uri],
        "grant_types" => ["authorization_code"],
        "response_types" => ["code"],
        "token_endpoint_auth_method" => "none"
      })

    client
  end

  defp independently(fun), do: Task.await(Task.async(fn -> Sandbox.unboxed_run(Repo, fun) end), 10_000)

  # Polls the database until the issuance's connection waits on a lock, up to a deadline
  # in time rather than a number of queries, so a slow database does not fail the test.
  defp await_lock(task, backend_pid, deadline) do
    if result = Task.yield(task, 0),
      do: flunk("the issuance escaped the user lock: #{inspect(result)}")

    %{rows: [[blocked]]} =
      Repo.query!("SELECT cardinality(pg_blocking_pids($1)) > 0", [backend_pid])

    cond do
      blocked ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("the issuance did not reach its row lock")

      true ->
        await_lock(task, backend_pid, deadline)
    end
  end
end
