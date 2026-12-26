defmodule Firmowid.Finances.BankAccount.DefaultRaceTest do
  @moduledoc """
  Two first accounts of a currency added at the same moment both succeed: the database allows one
  default account per currency, so without a lock the second would break its unique index.
  """

  # The race needs independent connections; sandboxed async tests can exhaust the pool.
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.LockRace

  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Repo
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  test "the second of two first accounts added at once is not the default" do
    owner = committed_owner()
    scope = Scope.new!(owner, owner.member.organization_id)

    # The account from the bank is written and not committed yet, so nobody else sees it.
    from_bank =
      paused([~s(INSERT INTO "bank_accounts")], fn ->
        Finances.sync_bank_account(
          %{iban: "PL44114020040000300201355361", currency: "PLN", gocardless_id: "account-1"},
          tenant: scope.tenant,
          actor: %SystemActor{org_id: scope.tenant, role: :bank_sync}
        )
      end)

    manual =
      blocked(fn ->
        Finances.create_manual_bank_account(
          %{iban: "PL17114020040000300201355362", currency: "PLN"},
          scope: scope
        )
      end)

    assert {:ok, {:ok, %{is_default: true}}} = resume(from_bank)
    assert {:ok, %{is_default: false}} = Task.await(manual, 10_000)
  end

  # Another connection sees only committed rows, so they are removed after the test.
  defp committed_owner do
    owner = independently(fn -> admin_fixture() end)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        assert {:ok, :ok} =
                 Repo.transaction(fn ->
                   Core.destroy_user_in_transaction(with_session_claims(owner))
                 end)
      end)
    end)

    owner
  end
end
