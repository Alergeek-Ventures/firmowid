defmodule Firmowid.Finances.BankAccountTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures

  alias Ash.Error.Changes.Required
  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Firmowid.Finances
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.BankAccount.Worker.SyncTransactions
  alias Firmowid.Finances.Requisition
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  describe "AshOban queue routing" do
    test "keeps sync_transactions on bank_data queue" do
      assert :bank_data ==
               AshOban.Info.oban_trigger(BankAccount, :sync_transactions).queue
    end
  end

  describe "sync_now" do
    setup do
      admin = admin_fixture()
      tenant = admin.member.organization_id

      requisition =
        Ash.Seed.seed!(Requisition, %{id: Ecto.UUID.generate(), status: :accepted}, tenant: tenant)

      account =
        Ash.Seed.seed!(
          BankAccount,
          %{
            iban: "PL44114020040000300201355370",
            currency: "PLN",
            gocardless_id: "account-1",
            requisition_id: requisition.id
          },
          tenant: tenant
        )

      {:ok, account: account, scope: %Scope{actor: admin, tenant: tenant}}
    end

    test "queues one synchronization no matter how many times it is asked for", ctx do
      Oban.Testing.with_testing_mode(:manual, fn ->
        # The scheduled synchronization counts too.
        AshOban.run_trigger(ctx.account, :sync_transactions)

        assert {:ok, _} = Finances.sync_bank_account_now(ctx.account.id, scope: ctx.scope)
        assert {:ok, _} = Finances.sync_bank_account_now(ctx.account.id, scope: ctx.scope)

        assert [_job] = all_enqueued(worker: SyncTransactions)
      end)
    end

    test "is refused with the next possible time while the bank's daily limit is used up", ctx do
      Ash.Seed.update!(ctx.account, %{sync_limited_until: ~U[2099-03-05 13:20:00Z]})

      Oban.Testing.with_testing_mode(:manual, fn ->
        assert {:error, %Invalid{errors: [%{field: :sync_limited_until, vars: vars}]}} =
                 Finances.sync_bank_account_now(ctx.account.id, scope: ctx.scope)

        assert vars[:time] == "05.03.2099, 14:20"
        assert [] = all_enqueued(worker: SyncTransactions)

        Ash.Seed.update!(ctx.account, %{sync_limited_until: ~U[2020-03-05 13:20:00Z]})
        assert {:ok, _} = Finances.sync_bank_account_now(ctx.account.id, scope: ctx.scope)
      end)
    end

    test "is refused without an active connection and to members who do not manage accounts",
         ctx do
      accountant = user_in_org_fixture(ctx.scope.tenant, %{role: :accountant})

      assert {:error, %Forbidden{}} =
               Finances.sync_bank_account_now(ctx.account.id,
                 scope: %Scope{actor: accountant, tenant: ctx.scope.tenant}
               )

      Ash.Seed.update!(ctx.account, %{suspended_by_plan_at: DateTime.utc_now()})

      assert {:error, %Invalid{errors: [%{field: :requisition_id}]}} =
               Finances.sync_bank_account_now(ctx.account.id, scope: ctx.scope)
    end
  end

  describe "bank account identity" do
    test "sync action creates distinct accounts for the same IBAN in distinct currencies" do
      admin = admin_fixture()
      scope = %Scope{actor: admin, tenant: admin.member.organization_id}
      iban = "PL44 1140 2004 0000 3002 0135 5361"

      assert {:ok, first} =
               sync_bank_account(scope, %{
                 iban: iban,
                 currency: "PLN",
                 gocardless_id: "account-pln"
               })

      assert {:ok, second} =
               sync_bank_account(scope, %{
                 iban: iban,
                 currency: "EUR",
                 gocardless_id: "account-eur"
               })

      refute first.id == second.id
      assert first.iban == second.iban
      assert first.currency != second.currency
    end

    test "reconnect upserts provider metadata without replacing the local account" do
      admin = admin_fixture()
      scope = %Scope{actor: admin, tenant: admin.member.organization_id}
      iban = "PL44 1140 2004 0000 3002 0135 5362"

      assert {:ok, account} =
               Finances.create_manual_bank_account(
                 %{iban: iban, currency: "pln", name: "Local account"},
                 scope: scope
               )

      requisition_id = Ecto.UUID.generate()
      Ash.Seed.seed!(Requisition, %{id: requisition_id}, tenant: scope.tenant)

      assert {:ok, reconnected} =
               sync_bank_account(scope, %{
                 iban: " pl44 1140 2004 0000 3002 0135 5362 ",
                 currency: " PLN ",
                 name: "Remote name",
                 gocardless_id: "new-account-id",
                 requisition_id: requisition_id,
                 institution_id: "new-institution",
                 institution_name: "New bank"
               })

      assert reconnected.id == account.id
      assert reconnected.iban == "PL44114020040000300201355362"
      assert reconnected.currency == "PLN"
      assert reconnected.name == "Local account"
      assert reconnected.gocardless_id == "new-account-id"
      assert reconnected.institution_id == "new-institution"
      assert reconnected.institution_name == "New bank"
    end

    test "normalizes IBAN and currency on manual creation" do
      admin = admin_fixture()
      scope = %Scope{actor: admin, tenant: admin.member.organization_id}

      assert {:ok, account} =
               Finances.create_manual_bank_account(
                 %{iban: " pl44 1140\t2004 0000 3002 0135 5363 ", currency: " eur "},
                 scope: scope
               )

      assert account.iban == "PL44114020040000300201355363"
      assert account.currency == "EUR"
    end

    test "rejects missing and empty currency and IBAN" do
      admin = admin_fixture()
      scope = %Scope{actor: admin, tenant: admin.member.organization_id}

      assert {:error, %Invalid{errors: errors}} =
               Finances.create_manual_bank_account(%{iban: "PL123", currency: ""}, scope: scope)

      assert Enum.any?(errors, &match?(%Required{field: :currency}, &1))

      assert {:error, %Invalid{errors: errors}} =
               Finances.create_manual_bank_account(%{iban: "PL123"}, scope: scope)

      assert Enum.any?(errors, &match?(%Required{field: :currency}, &1))

      assert {:error, %Invalid{errors: errors}} =
               Finances.create_manual_bank_account(%{iban: "", currency: "PLN"}, scope: scope)

      assert Enum.any?(errors, &match?(%Required{field: :iban}, &1))
    end
  end

  describe "default account of a currency" do
    setup do
      admin = admin_fixture()
      {:ok, scope: %Scope{actor: admin, tenant: admin.member.organization_id}}
    end

    test "is the first one the bank returns, whatever comes later", %{scope: scope} do
      first = %{iban: "PL44114020040000300201355361", currency: "PLN", gocardless_id: "first"}

      assert {:ok, %{is_default: true} = account} = sync_bank_account(scope, first)

      assert {:ok, %{is_default: false} = second} =
               sync_bank_account(scope, %{iban: "PL17114020040000300201355362", currency: "PLN"})

      assert {:ok, %{is_default: true}} =
               sync_bank_account(scope, %{iban: "PL87114020040000300201355363", currency: "EUR"})

      assert {:ok, %{is_default: false}} =
               Finances.create_manual_bank_account(
                 %{iban: "PL60114020040000300201355364", currency: "pln"},
                 scope: scope
               )

      # Reconnecting the bank keeps the choice, both the automatic one and the user's.
      assert {:ok, %{is_default: true}} = sync_bank_account(scope, first)
      Finances.update_bank_account!(second, %{is_default: true}, scope: scope)

      assert {:ok, %{is_default: false}} =
               sync_bank_account(scope, %{first | gocardless_id: "reconnected"})

      assert {:ok, %{id: default_id}} =
               Finances.get_default_bank_account_for_currency("PLN", scope)

      assert default_id == second.id
      refute default_id == account.id
    end

    test "is the first one added by hand, separately in every organization", %{scope: scope} do
      other_admin = admin_fixture()
      other_scope = %Scope{actor: other_admin, tenant: other_admin.member.organization_id}

      for scope <- [scope, other_scope] do
        assert {:ok, %{is_default: true}} =
                 Finances.create_manual_bank_account(
                   %{iban: "PL44114020040000300201355361", currency: "PLN"},
                   scope: scope
                 )
      end
    end
  end

  describe "organization admin" do
    test "cannot read other organizations' accounts or run the sync and plan actions" do
      admin = admin_fixture()
      scope = %Scope{actor: admin, tenant: admin.member.organization_id}
      other_organization_id = admin_fixture().member.organization_id

      Ash.Seed.seed!(
        BankAccount,
        %{iban: "PL61109010140000071219812874", currency: "PLN", gocardless_id: "other-account"},
        tenant: other_organization_id
      )

      account =
        Ash.Seed.seed!(
          BankAccount,
          %{
            iban: "PL27114020040000300201355387",
            currency: "PLN",
            gocardless_id: "own-account",
            suspended_by_plan_at: DateTime.utc_now()
          },
          tenant: scope.tenant
        )

      assert {:ok, []} = Finances.list_bank_accounts_for_sync(actor: admin)

      assert {:error, %Forbidden{}} =
               Finances.sync_bank_account(%{iban: "PL1", currency: "PLN"}, scope: scope)

      assert {:error, %Forbidden{}} =
               Finances.restore_bank_account_from_plan(account, scope: scope)

      assert {:error, %Forbidden{}} = BankAccount.sync_from_gocardless(account, scope: scope)
      assert {:error, %Forbidden{}} = BankAccount.mark_sync_failed(account, scope: scope)
    end
  end

  defp sync_bank_account(scope, attrs) do
    actor = %SystemActor{org_id: scope.tenant, role: :bank_sync}
    Finances.sync_bank_account(attrs, tenant: scope.tenant, actor: actor)
  end
end
