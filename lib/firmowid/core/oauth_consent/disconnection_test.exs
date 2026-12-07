defmodule Firmowid.Core.OauthConsent.DisconnectionTest do
  @moduledoc """
  Checks that ending OAuth connections runs in the lock order of
  `Firmowid.Core.OauthConsent` against every concurrent use of them: an approval
  holding its consent, a disconnect holding its revoked refresh token, a token
  exchange holding the person or its consumed code, an archival holding its member
  and a company's deletion holding its members. Each race pauses one side right after it took its lock and lets the other
  side block on it before resuming.
  """

  # The races need independent connections; sandboxed async tests can exhaust the pool.
  use FirmowidWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures

  alias AshAuthentication.Oauth2Server.Authorize
  alias AshAuthentication.Oauth2Server.PKCE
  alias AshAuthentication.Oauth2Server.Register
  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.Core
  alias Firmowid.Core.Member
  alias Firmowid.Core.OauthAuthorizationCode
  alias Firmowid.Core.OauthConsent
  alias Firmowid.Core.OauthRefreshToken
  alias Firmowid.Core.User
  alias Firmowid.Oauth2Server
  alias Firmowid.Repo

  require Ash.Query

  @auth_context %{private: %{ash_authentication?: true}}
  @redirect_uri "https://example.com/oauth/callback"

  for ending <- [:disconnect, :leave_organization, :password_change] do
    test "an approval widening the consent finishes before a concurrent #{ending}" do
      %{user: user, client: client, organization_id: organization_id} =
        connection = committed_connection()

      # The approval holds the consent it read for update and has not locked the person yet.
      approval =
        paused(["oauth_consents", "FOR UPDATE"], fn ->
          Authorize.grant_consent!(Oauth2Server, user, client, "api mcp", tenant: organization_id)
        end)

      ending = blocked(fn -> end_connection(unquote(ending), connection) end)

      assert {:ok, %OauthConsent{scope: "mcp api"}} = resume(approval)
      assert {:ok, _ended} = Task.await(ending, 10_000)
      assert rows(OauthConsent, user) == []
    end
  end

  test "deleting an account waits for a concurrent disconnect of one of its apps" do
    %{user: user, client: client, organization_id: organization_id} =
      connection = committed_connection()

    issue_grants(user, client, organization_id)

    # The disconnect holds its consent, the person and the refresh token it revoked.
    disconnect =
      paused(["UPDATE", "oauth_refresh_tokens", "revoked_at"], fn ->
        end_connection(:disconnect, connection)
      end)

    deletion = blocked(fn -> destroy_user(user) end)

    assert {:ok, {:ok, %OauthConsent{}}} = resume(disconnect)
    assert :ok = Task.await(deletion, 10_000)

    for resource <- [OauthConsent, OauthAuthorizationCode, OauthRefreshToken],
        do: assert(rows(resource, user) == [])
  end

  test "deleting an organization waits for a token exchange in it" do
    %{user: user, owner: owner, client: client, organization_id: organization_id} =
      committed_connection()

    verifier = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
    code = independently(fn -> issue_code(user, client, organization_id, verifier) end)

    # The exchange holds the person and the code it consumed, and has not issued the refresh token yet.
    exchange =
      paused(["UPDATE", "oauth_authorization_codes", "consumed_at"], fn ->
        exchange_code(code, client, verifier)
      end)

    deletion =
      blocked(fn ->
        organization = Core.get_organization!(organization_id, authorize?: false)

        {result, _log} =
          with_log(fn ->
            Core.destroy_organization(organization, actor: with_session_claims(owner))
          end)

        result
      end)

    assert {:ok, exchanged} = resume(exchange)
    assert %{"access_token" => access_token} = json_response(exchanged, 200)
    assert :ok = Task.await(deletion, 10_000)

    for resource <- [OauthConsent, OauthAuthorizationCode, OauthRefreshToken],
        do: assert(rows(resource, user) == [])

    assert json_response(mcp_request(access_token), 401)
  end

  test "deleting an owner's account waits for a token exchange in the company they own" do
    %{owner: owner, client: client, organization_id: organization_id} = committed_connection()
    verifier = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

    code =
      independently(fn ->
        Authorize.grant_consent!(Oauth2Server, owner, client, "mcp", tenant: organization_id)
        issue_code(owner, client, organization_id, verifier)
      end)

    # The exchange holds the owner and has not consumed the code yet.
    exchange =
      paused(["\"users\"", "FOR UPDATE"], fn -> exchange_code(code, client, verifier) end)

    deletion = blocked(fn -> destroy_user(owner) end)

    assert {:ok, exchanged} = resume(exchange)
    assert %{"access_token" => access_token} = json_response(exchanged, 200)
    assert :ok = Task.await(deletion, 10_000)

    for resource <- [OauthConsent, OauthAuthorizationCode, OauthRefreshToken],
        do: assert(rows(resource, owner) == [])

    assert mcp_request(access_token).status == 401
  end

  test "deleting an account waits for a concurrent archival of one of its members" do
    %{user: user, organization_id: organization_id} = connection = committed_connection()

    # The archival holds the member and has not ended the connections yet.
    archival =
      paused(["UPDATE", "\"members\"", "archived_at"], fn ->
        end_connection(:leave_organization, connection)
      end)

    deletion = blocked(fn -> destroy_user(user) end)

    assert {:ok, {:ok, _archived}} = resume(archival)
    assert :ok = Task.await(deletion, 10_000)
    assert rows(OauthConsent, user) == []

    assert %Member{user_id: nil, archived_at: %Date{}} =
             independently(fn ->
               Core.get_member!(user.member.id, tenant: organization_id, authorize?: false)
             end)
  end

  test "deleting an owner's account waits for a concurrent deletion of the company they own" do
    %{owner: owner, client: client, organization_id: organization_id} = committed_connection()

    independently(fn ->
      Authorize.grant_consent!(Oauth2Server, owner, client, "mcp", tenant: organization_id)
    end)

    # The company's deletion holds its members and has not ended its connections yet.
    company_deletion =
      paused(["DELETE", "\"members\""], fn ->
        organization = Core.get_organization!(organization_id, authorize?: false)

        {result, _log} =
          with_log(fn ->
            Core.destroy_organization(organization, actor: with_session_claims(owner))
          end)

        result
      end)

    deletion = blocked(fn -> destroy_user(owner) end)

    assert {:ok, :ok} = resume(company_deletion)
    assert :ok = Task.await(deletion, 10_000)
    assert rows(OauthConsent, owner) == []
  end

  test "deleting an owner of two companies and a password change of their employee lock connections by id" do
    %{owner: owner, user: user, client: client, organization_id: first_id} =
      committed_connection()

    # The employee's connection in the second company is newer than in the first, and
    # the deletion reaches the second company first: its owner's member is newer.
    independently(fn ->
      second_id =
        %{nip: unique_nip(), name: "Druga firma", owner_name: "Druga"}
        |> Core.create_organization!(actor: owner)
        |> Map.fetch!(:id)

      Ash.Seed.seed!(Member, %{user_id: user.id, organization_id: second_id, role: :employee})
      Authorize.grant_consent!(Oauth2Server, user, client, "mcp", tenant: second_id)
    end)

    # The deletion has deleted the second company and ended its connections.
    deletion = paused(["DELETE", "\"organizations\""], fn -> destroy_user(owner) end)
    password_change = blocked(fn -> end_connection(:password_change, %{user: user}) end)

    assert {:ok, :ok} = resume(deletion)
    assert {:ok, %User{}} = Task.await(password_change, 10_000)
    assert rows(OauthConsent, user) == []

    assert independently(fn ->
             Core.get_organization(first_id, authorize?: false, not_found_error?: false)
           end) == {:ok, nil}
  end

  test "a plan change switching a member off waits for that member's token exchange" do
    %{user: user, client: client, organization_id: organization_id} = committed_connection()
    verifier = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

    switch_off_on_free_plan(user, organization_id)
    code = independently(fn -> issue_code(user, client, organization_id, verifier) end)

    # The exchange holds the member's account and has not consumed the code yet.
    exchange =
      paused(["\"users\"", "FOR UPDATE"], fn -> exchange_code(code, client, verifier) end)

    plan_change = blocked(fn -> lower_plan(organization_id) end)

    assert {:ok, exchanged} = resume(exchange)
    assert %{"access_token" => access_token} = json_response(exchanged, 200)
    assert {:ok, %{billing_plan: :free}} = Task.await(plan_change, 10_000)

    assert %Member{archived_at: %Date{}, suspended_by_plan_at: %DateTime{}} =
             independently(fn ->
               Core.get_member!(user.member.id, tenant: organization_id, authorize?: false)
             end)

    assert rows(OauthConsent, user) == []
    assert Enum.all?(rows(OauthRefreshToken, user), & &1.revoked_at)
    assert mcp_request(access_token).status == 401
  end

  test "a plan change switching members off waits for a concurrent deletion of the company" do
    %{owner: owner, user: user, organization_id: organization_id} = committed_connection()
    switch_off_on_free_plan(user, organization_id)

    # The deletion holds the company's members and has not locked its row yet.
    company_deletion =
      paused(["\"members\"", "FOR UPDATE"], fn ->
        organization = Core.get_organization!(organization_id, authorize?: false)

        {result, _log} =
          with_log(fn ->
            Core.destroy_organization(organization, actor: with_session_claims(owner))
          end)

        result
      end)

    plan_change = blocked(fn -> lower_plan(organization_id) end)

    assert {:ok, :ok} = resume(company_deletion)
    # The plan change finds the company gone.
    assert {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{}]}} =
             Task.await(plan_change, 10_000)
  end

  @doc """
  Pauses the query that `paused/2` named in the calling process after it executed:
  Ecto emits the query event once the statement has run, so its locks are held.
  """
  @spec pause([atom()], map(), map(), pid()) :: :ok
  def pause(_event, _measurements, %{query: query}, parent) do
    with fragments when is_list(fragments) <- Process.get(:pause_after_query),
         true <- Enum.all?(fragments, &String.contains?(query, &1)) do
      Process.delete(:pause_after_query)
      send(parent, {:paused, self()})

      receive do
        :resume -> :ok
      after
        10_000 -> raise "query pause timed out"
      end
    end

    :ok
  end

  # Runs `fun` on its own connection until the first query containing every
  # fragment, and returns once it is paused there.
  defp paused(fragments, fun) do
    handler = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(handler, [:firmowid, :repo, :query], &__MODULE__.pause/4, self())
    on_exit(fn -> :telemetry.detach(handler) end)

    task =
      Task.async(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          Process.put(:pause_after_query, fragments)
          outcome(fun)
        end)
      end)

    assert_receive {:paused, pid}, 10_000
    {task, pid}
  end

  defp resume({task, pid}) do
    send(pid, :resume)
    Task.await(task, 10_000)
  end

  # Starts `fun` on its own connection and returns once it waits for a lock the
  # paused side holds.
  defp blocked(fun) do
    parent = self()

    task =
      Task.async(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          %{rows: [[backend_pid]]} = Repo.query!("SELECT pg_backend_pid()")
          send(parent, {:backend, backend_pid})
          fun.()
        end)
      end)

    assert_receive {:backend, backend_pid}, 10_000
    await_lock(task, backend_pid, System.monotonic_time(:millisecond) + 10_000)
    task
  end

  # A raised error is returned, so a failed race reports the database error.
  defp outcome(fun) do
    {:ok, fun.()}
  rescue
    error -> {:error, error}
  end

  # Polls until the connection waits on a lock, up to a deadline in time rather than
  # a number of queries, so a slow database does not fail the test.
  defp await_lock(task, backend_pid, deadline) do
    if result = Task.yield(task, 0),
      do: flunk("the second side escaped the lock: #{inspect(result)}")

    %{rows: [[blocked]]} =
      Repo.query!("SELECT cardinality(pg_blocking_pids($1)) > 0", [backend_pid])

    cond do
      blocked ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("the second side did not reach its lock")

      true ->
        await_lock(task, backend_pid, deadline)
    end
  end

  # The Free plan keeps two people, the owner and the earliest employee, and the
  # company's decision ended long ago, so lowering its plan switches `user`, the newest
  # employee, off at once.
  defp switch_off_on_free_plan(user, organization_id) do
    earlier =
      independently(fn ->
        earlier = user_in_org_fixture(organization_id)

        Ash.Seed.update!(earlier.member, %{
          inserted_at: DateTime.shift(user.member.inserted_at, day: -1)
        })

        Ash.Seed.update!(Core.get_organization!(organization_id, authorize?: false), %{
          plan_limit_decision_on: ~D[2020-01-01],
          plan_limit_free_month_used_at: ~U[2020-01-01 00:00:00Z]
        })

        earlier
      end)

    on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> destroy_user(earlier) end) end)
  end

  defp lower_plan(organization_id) do
    organization = Core.get_organization!(organization_id, authorize?: false)
    Core.update_organization_billing_plan(organization, %{billing_plan: :free}, authorize?: false)
  end

  defp destroy_user(user) do
    {result, _log} = with_log(fn -> Core.destroy_user(user, actor: with_session_claims(user)) end)
    result
  end

  defp exchange_code(code, client, verifier) do
    post(build_conn(), "/oauth/token", %{
      "grant_type" => "authorization_code",
      "code" => code.id,
      "client_id" => client.id,
      "redirect_uri" => @redirect_uri,
      "code_verifier" => verifier
    })
  end

  defp mcp_request(access_token) do
    independently(fn ->
      build_conn()
      |> put_req_header("authorization", "Bearer #{access_token}")
      |> post("/mcp", %{})
    end)
  end

  defp end_connection(:disconnect, %{user: user, client: client}) do
    consent =
      Enum.find(
        OauthConsent.list!(%{user_id: user.id}, actor: user),
        &(&1.client_id == client.id)
      )

    with :ok <- Core.disconnect_connected_app(user, consent), do: {:ok, consent}
  end

  defp end_connection(:leave_organization, %{user: user, owner: owner}) do
    Core.archive_member(user.member, actor: owner, tenant: user.member.organization_id)
  end

  defp end_connection(:password_change, %{user: user}) do
    Core.change_password(
      user,
      %{
        current_password: valid_user_password(),
        password: String.reverse(valid_user_password()),
        password_confirmation: String.reverse(valid_user_password())
      },
      actor: user
    )
  end

  # The races need rows another connection can see, so they are written outside the
  # sandbox transaction and removed after the test.
  defp committed_connection do
    connection =
      independently(fn ->
        owner = admin_fixture(%{plan: :przedsiebiorca})
        user = user_in_org_fixture(owner.member.organization_id)
        client = register_client()

        Authorize.grant_consent!(Oauth2Server, user, client, "mcp", tenant: owner.member.organization_id)

        %{owner: owner, user: user, client: client, organization_id: owner.member.organization_id}
      end)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        # A race may have deleted the account or the organization already.
        for user <- [connection.user, connection.owner],
            match?({:ok, %User{}}, Core.get_user(user.id, authorize?: false)) do
          assert {:ok, :ok} =
                   Repo.transaction(fn ->
                     Core.destroy_user_in_transaction(with_session_claims(user))
                   end)
        end

        Ash.destroy!(connection.client, context: @auth_context)
      end)
    end)

    connection
  end

  defp issue_grants(user, client, organization_id) do
    independently(fn ->
      issue_code(user, client, organization_id, "verifier")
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
          expires_at: DateTime.shift(DateTime.utc_now(), minute: 5)
        },
        context: @auth_context,
        tenant: organization_id
      )
    end)
  end

  defp issue_code(user, client, organization_id, verifier) do
    {:ok, validated} =
      Authorize.validate_request(Oauth2Server, %{
        "client_id" => client.id,
        "response_type" => "code",
        "redirect_uri" => @redirect_uri,
        "code_challenge" => PKCE.challenge(verifier),
        "code_challenge_method" => "S256",
        "scope" => "mcp"
      })

    Authorize.issue_code!(Oauth2Server, user, validated, tenant: organization_id)
  end

  defp register_client do
    {:ok, client, _response} =
      Register.register(Oauth2Server, %{
        "client_name" => "Connection lock order #{System.unique_integer([:positive])}",
        "redirect_uris" => [@redirect_uri],
        "grant_types" => ["authorization_code", "refresh_token"],
        "response_types" => ["code"],
        "token_endpoint_auth_method" => "none"
      })

    client
  end

  defp rows(resource, user) do
    independently(fn ->
      resource
      |> Ash.Query.filter(user_id == ^user.id)
      |> Ash.read!(context: @auth_context)
    end)
  end

  defp independently(fun), do: Task.await(Task.async(fn -> Sandbox.unboxed_run(Repo, fun) end), 10_000)
end
