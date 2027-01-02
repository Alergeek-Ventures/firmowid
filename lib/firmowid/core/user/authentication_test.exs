defmodule Firmowid.Core.User.AuthenticationTest do
  @moduledoc "Regression coverage for membership and password revocation across authentication entry points."

  # Races need independent connections; sandboxed async tests can exhaust the pool.
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.AuthEmailHelpers

  alias Ash.Error.Forbidden
  alias AshAuthentication.Errors.CannotConfirmUnconfirmedUser
  alias AshAuthentication.Errors.UnconfirmedUser
  alias AshAuthentication.Info
  alias AshAuthentication.Plug.Helpers
  alias AshAuthentication.Strategy
  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.Core
  alias Firmowid.Core.Terms
  alias Firmowid.Core.Token
  alias Firmowid.Core.User
  alias Firmowid.Core.UserIdentity

  @authentication_context %{private: %{ash_authentication?: true}}

  test "Google cannot take over an unconfirmed password account, and nothing on it changes" do
    user = Core.load_member(user_fixture())
    organization_id = user.member.organization_id
    key = Core.create_api_key!(%{name: "Skrypt"}, actor: user, tenant: organization_id)

    assert is_nil(user.confirmed_at)
    tokens_before = Token.read!(context: @authentication_context)

    assert {:error, %Forbidden{errors: errors}} =
             User.register_with_google(
               google_user_info(user),
               %{"access_token" => "test-google-token"},
               context: @authentication_context
             )

    assert Enum.any?(errors, &match?(%CannotConfirmUnconfirmedUser{}, &1))
    assert [] = UserIdentity.read!(actor: user)
    assert Token.read!(context: @authentication_context) == tokens_before
    assert [%{id: id}] = Core.list_api_keys!(actor: user, tenant: organization_id)
    assert id == key.id

    stored = User.get!(user.id, actor: user)
    assert is_nil(stored.confirmed_at)
    assert stored.hashed_password == user.hashed_password
  end

  test "a new account created through Google records the accepted terms" do
    user_info = %{"sub" => "google-new", "email" => unique_user_email(), "email_verified" => true}

    assert {:ok, user} =
             User.register_with_google(
               user_info,
               %{"access_token" => "test-google-token"},
               context: @authentication_context
             )

    refute Ash.Resource.get_metadata(user, :upsert_skipped)
    created = User.get!(user.id, actor: user)
    assert created.terms_accepted_at
    assert created.terms_accepted_version == Terms.version()
  end

  test "an existing account signing in through Google does not get the accepted terms" do
    # Seeded without an action, like an account created before acceptance was recorded.
    user =
      User
      |> Ash.Seed.seed!(%{email: unique_user_email(), confirmed_at: DateTime.utc_now()})
      |> Core.load_member()

    assert {:ok, signed_in} =
             User.register_with_google(
               google_user_info(user),
               %{"access_token" => "test-google-token"},
               context: @authentication_context
             )

    assert signed_in.id == user.id
    assert Ash.Resource.get_metadata(signed_in, :upsert_skipped)
    unchanged = User.get!(user.id, actor: user)
    assert is_nil(unchanged.terms_accepted_at)
    assert is_nil(unchanged.terms_accepted_version)
  end

  describe "confirmation of a password account" do
    setup do
      {:ok, password_strategy} = Info.strategy(User, :password)
      {:ok, confirm_strategy} = Info.strategy(User, :confirm)
      %{password_strategy: password_strategy, confirm_strategy: confirm_strategy}
    end

    test "the emailed token alone does not confirm it; its signed-in holder does", %{
      confirm_strategy: strategy
    } do
      user =
        valid_user_attributes()
        |> Core.register_with_password!(authorize?: false)
        |> Core.load_member()

      params = %{"confirm" => extract_token_from_email!("/potwierdz-email/")}

      for actor <- [nil, user_fixture()] do
        assert {:error, %Forbidden{errors: [%UnconfirmedUser{}]}} =
                 Strategy.action(strategy, :confirm, params, actor: actor)
      end

      assert is_nil(User.get!(user.id, actor: user).confirmed_at)
      assert {:ok, confirmed} = Strategy.action(strategy, :confirm, params, actor: user)
      assert confirmed.confirmed_at
    end

    test "the emailed token alone does not confirm an email change; its signed-in holder does", %{
      confirm_strategy: strategy
    } do
      user = Ash.Seed.update!(user_fixture(), %{confirmed_at: DateTime.utc_now()})
      drain_sent_emails()
      new_email = unique_user_email()

      Core.change_email!(user, %{email: new_email, current_password: valid_user_password()}, actor: user)

      # The old address stays until the change is confirmed, and so does its confirmation.
      assert User.get!(user.id, actor: user).confirmed_at

      params = %{"confirm" => extract_token_from_email!("/potwierdz-email/")}

      for actor <- [nil, user_fixture()] do
        assert {:error, %Forbidden{errors: [%UnconfirmedUser{}]}} =
                 Strategy.action(strategy, :confirm, params, actor: actor)
      end

      assert to_string(User.get!(user.id, actor: user).email) == to_string(user.email)
      assert {:ok, confirmed} = Strategy.action(strategy, :confirm, params, actor: user)
      assert to_string(confirmed.email) == new_email
    end

    test "a password reset confirms it and shuts out the earlier password and sessions", %{
      password_strategy: strategy
    } do
      user = Core.register_with_password!(valid_user_attributes(), authorize?: false)
      credentials = %{"email" => to_string(user.email), "password" => valid_user_password()}
      {:ok, signed_in} = Strategy.action(strategy, :sign_in, credentials, [])
      drain_sent_emails()

      :ok = Strategy.action(strategy, :reset_request, %{"email" => credentials["email"]}, [])
      reset_token = extract_token_from_email!("/resetuj-haslo/")
      new_password = String.reverse(valid_user_password())

      assert {:ok, reset} =
               Strategy.action(
                 strategy,
                 :reset,
                 %{"reset_token" => reset_token, "password" => new_password},
                 []
               )

      assert reset.confirmed_at
      assert {:error, _} = Strategy.action(strategy, :sign_in, credentials, [])

      assert :invalid ==
               Helpers.authenticate_resource_from_session(
                 User,
                 %{"user_token" => signed_in.__metadata__.token},
                 :firmowid,
                 []
               )

      assert {:ok, linked} =
               User.register_with_google(
                 google_user_info(user),
                 %{"access_token" => "test-google-token"},
                 context: @authentication_context
               )

      assert linked.id == user.id
    end
  end

  describe "links and codes sent before the credentials change" do
    setup do
      user = Ash.Seed.update!(user_fixture(), %{confirmed_at: DateTime.utc_now()})
      %{user: user, email: to_string(user.email), new_email: unique_user_email()}
    end

    test "a confirmed new address ends them, and the session stays", %{
      user: user,
      email: email,
      new_email: new_email
    } do
      reset_token = request_reset_token(email)
      # Typed in another case than the account stores it.
      code = request_code(String.upcase(email))
      new_address_code = request_code(new_email)

      change_email(user, new_email)

      assert {:error, _} = reset_password(reset_token)
      assert {:error, _} = sign_in_with_code(email, code)
      assert {:error, _} = sign_in_with_code(new_email, new_address_code)
      assert {:ok, _user} = session_user(user.__metadata__.token)

      assert {:ok, signed_in} = sign_in_with_code(new_email, request_code(new_email))
      assert signed_in.id == user.id
      assert {:ok, reset} = reset_password(request_reset_token(new_email))
      assert reset.id == user.id
    end

    test "they work until the new address is confirmed", %{
      user: user,
      email: email,
      new_email: new_email
    } do
      reset_token = request_reset_token(email)
      code = request_code(email)

      Core.change_email!(
        user,
        %{email: new_email, current_password: valid_user_password()},
        actor: user
      )

      assert {:ok, _user} = sign_in_with_code(email, code)
      assert {:ok, _user} = reset_password(reset_token)
    end

    test "a new address leaves another person's links and codes", %{
      user: user,
      new_email: new_email
    } do
      other = Ash.Seed.update!(user_fixture(), %{confirmed_at: DateTime.utc_now()})
      reset_token = request_reset_token(to_string(other.email))
      code = request_code(to_string(other.email))

      change_email(user, new_email)

      assert {:ok, _user} = sign_in_with_code(to_string(other.email), code)
      assert {:ok, _user} = reset_password(reset_token)
    end

    test "a changed password ends them", %{user: user, email: email} do
      reset_token = request_reset_token(email)
      code = request_code(email)
      new_password = String.reverse(valid_user_password())

      Core.change_password!(
        user,
        %{
          current_password: valid_user_password(),
          password: new_password,
          password_confirmation: new_password
        },
        actor: user
      )

      assert {:error, _} = reset_password(reset_token)
      assert {:error, _} = sign_in_with_code(email, code)
      assert {:ok, _user} = sign_in_with_code(email, request_code(email))
      assert {:ok, _user} = reset_password(request_reset_token(email))
    end

    test "a password changed on a page opened before the address changed ends them too", %{
      user: user,
      new_email: new_email
    } do
      change_email(user, new_email)
      code = request_code(new_email)
      new_password = String.reverse(valid_user_password())

      # `user` still carries the previous address.
      Core.change_password!(
        user,
        %{
          current_password: valid_user_password(),
          password: new_password,
          password_confirmation: new_password
        },
        actor: user
      )

      assert {:error, _} = sign_in_with_code(new_email, code)
    end

    test "a password reset ends the other ones and signs in", %{email: email} do
      other_reset_token = request_reset_token(email)
      reset_token = request_reset_token(email)
      code = request_code(email)

      assert {:ok, reset} = reset_password(reset_token)
      assert {:ok, _user} = session_user(reset.__metadata__.token)
      assert {:error, _} = reset_password(other_reset_token)
      assert {:error, _} = sign_in_with_code(email, code)
      assert {:ok, _user} = sign_in_with_code(email, request_code(email))
    end
  end

  describe "account authentication" do
    setup do
      admin = admin_fixture()
      user = user_in_org_fixture(admin.member.organization_id)
      user = Ash.Seed.update!(user, %{confirmed_at: DateTime.utc_now()})
      {:ok, password_strategy} = Info.strategy(User, :password)

      %{admin: admin, user: user, password_strategy: password_strategy}
    end

    test "an archived member signs in to an account without an organization", %{
      admin: admin,
      user: user,
      password_strategy: strategy
    } do
      {:ok, _member} =
        Core.archive_member(user.member, actor: admin, tenant: user.member.organization_id)

      params = %{email: to_string(user.email), password: valid_user_password()}
      assert {:ok, signed_in} = Strategy.action(strategy, :sign_in, params, [])
      assert signed_in.id == user.id
      assert Core.load_member(signed_in).member == nil
      assert is_binary(signed_in.__metadata__.token)
    end

    test "an admin still lists the archived member", %{admin: admin, user: user} do
      {:ok, _member} =
        Core.archive_member(user.member, actor: admin, tenant: user.member.organization_id)

      assert [archived] =
               Core.list_users!(%{status: :archived},
                 actor: admin,
                 tenant: admin.member.organization_id
               )

      assert archived.id == user.id
    end

    test "a linked active Google account retains its local identity when the provider email changes",
         %{
           user: user
         } do
      user_info = google_user_info(user)
      oauth_tokens = %{"access_token" => "test-google-token"}

      assert {:ok, linked} =
               User.register_with_google(user_info, oauth_tokens, context: @authentication_context)

      changed_email = unique_user_email()
      user_info = Map.put(user_info, "email", changed_email)

      assert {:ok, signed_in} =
               User.register_with_google(user_info, oauth_tokens, context: @authentication_context)

      assert signed_in.id == linked.id
      assert signed_in.email == user.email
      assert is_binary(signed_in.__metadata__.token)
      assert [%{user_id: user_id}] = UserIdentity.read!(actor: user)
      assert user_id == user.id

      assert {:ok, nil} =
               User.get_by_email(%{email: changed_email},
                 context: @authentication_context,
                 not_found_error?: false
               )
    end
  end

  for method <- [:password, :remember_me, :remember_me_before_lock] do
    test "password changes revoke sessions issued by an overlapping #{method} sign-in" do
      method = unquote(method)
      parent = self()

      user =
        independently(fn ->
          Core.register_with_password!(valid_user_attributes(), authorize?: false)
        end)

      on_exit(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          User.destroy!(user, authorize?: false)
        end)
      end)

      {action, params} = sign_in_params(method, user)

      sign_in =
        Task.async(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            method
            |> paused_sign_in(action, params, parent)
            |> Ash.read_one()
          end)
        end)

      assert_receive {:credentials_read, sign_in_pid}, 10_000

      password_change =
        Task.async(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            %{rows: [[backend_pid]]} = Repo.query!("SELECT pg_backend_pid()")
            send(parent, {:password_backend, backend_pid})

            Core.change_password(
              user,
              %{
                current_password: valid_user_password(),
                password: String.reverse(valid_user_password()),
                password_confirmation: String.reverse(valid_user_password())
              },
              actor: user
            )
          end)
        end)

      assert_receive {:password_backend, backend_pid}, 10_000

      await_revocation(method, password_change, backend_pid)

      send(sign_in_pid, :continue)
      sign_in_result = Task.await(sign_in, 10_000)

      finish_revocation(method, password_change)

      assert_revoked_sign_in(method, sign_in_result)
    end
  end

  defp request_reset_token(email) do
    drain_sent_emails()

    :ok =
      Strategy.action(Info.strategy!(User, :password), :reset_request, %{"email" => email}, [])

    extract_token_from_email!("/resetuj-haslo/")
  end

  defp reset_password(token) do
    params = %{"reset_token" => token, "password" => "a password set by a reset"}
    Strategy.action(Info.strategy!(User, :password), :reset, params, [])
  end

  defp request_code(email) do
    drain_sent_emails()
    :ok = Strategy.action(Info.strategy!(User, :otp), :request, %{"email" => email}, [])
    extract_code_from_email!()
  end

  defp sign_in_with_code(email, code),
    do: Strategy.action(Info.strategy!(User, :otp), :sign_in, %{"email" => email, "otp" => code}, [])

  defp change_email(user, new_email) do
    drain_sent_emails()

    Core.change_email!(user, %{email: new_email, current_password: valid_user_password()}, actor: user)

    params = %{"confirm" => extract_token_from_email!("/potwierdz-email/")}

    {:ok, changed} =
      Strategy.action(Info.strategy!(User, :confirm), :confirm, params, actor: user)

    assert to_string(changed.email) == new_email
  end

  defp session_user(token) do
    Helpers.authenticate_resource_from_session(User, %{"user_token" => token}, :firmowid, [])
  end

  defp await_revocation(:remember_me_before_lock, task, _backend_pid), do: assert({:ok, _user} = Task.await(task, 10_000))

  defp await_revocation(_method, task, backend_pid), do: await_password_change(task, backend_pid, 2_000)

  defp finish_revocation(:remember_me_before_lock, _task), do: :ok
  defp finish_revocation(_method, task), do: assert({:ok, _user} = Task.await(task, 10_000))

  defp paused_sign_in(:remember_me_before_lock, action, params, parent) do
    User
    |> Ash.Query.for_read(action, params, context: @authentication_context)
    |> Ash.Query.before_action(fn query ->
      pause_sign_in(parent)
      query
    end)
  end

  defp paused_sign_in(_method, action, params, parent) do
    User
    |> Ash.Query.after_action(fn _query, users ->
      pause_sign_in(parent)
      {:ok, users}
    end)
    |> Ash.Query.for_read(action, params, context: @authentication_context)
  end

  defp pause_sign_in(parent) do
    send(parent, {:credentials_read, self()})

    receive do
      :continue -> :ok
    after
      10_000 -> raise "sign-in barrier timed out"
    end
  end

  defp assert_revoked_sign_in(:remember_me_before_lock, result), do: assert({:error, _} = result)

  defp assert_revoked_sign_in(_method, result) do
    assert {:ok, signed_in} = result

    assert :invalid ==
             Sandbox.unboxed_run(Repo, fn ->
               Helpers.authenticate_resource_from_session(
                 User,
                 %{"user_token" => signed_in.__metadata__.token},
                 :firmowid,
                 []
               )
             end)
  end

  defp sign_in_params(:password, user) do
    {:sign_in_with_password, %{email: user.email, password: valid_user_password()}}
  end

  defp sign_in_params(method, user) when method in [:remember_me, :remember_me_before_lock] do
    {:ok, token, _claims} =
      independently(fn ->
        AshAuthentication.Jwt.token_for_user(user, %{"purpose" => "remember_me"}, purpose: :remember_me)
      end)

    {:sign_in_with_remember_me, %{token: token}}
  end

  defp await_password_change(_task, _backend_pid, 0), do: flunk("password change did not reach its row lock")

  defp await_password_change(task, backend_pid, attempts) do
    if result = Task.yield(task, 0),
      do: flunk("password change escaped the sign-in lock: #{inspect(result)}")

    %{rows: [[blocked]]} =
      Repo.query!("SELECT cardinality(pg_blocking_pids($1)) > 0", [backend_pid])

    if blocked, do: :ok, else: await_password_change(task, backend_pid, attempts - 1)
  end

  defp independently(fun), do: Task.await(Task.async(fn -> Sandbox.unboxed_run(Repo, fun) end), 10_000)

  defp google_user_info(user) do
    %{
      "sub" => "google-#{user.id}",
      "email" => to_string(user.email),
      "email_verified" => true,
      "name" => "Google User"
    }
  end
end
