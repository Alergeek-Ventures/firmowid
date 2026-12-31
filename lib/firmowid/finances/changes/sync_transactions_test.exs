defmodule Firmowid.Finances.Changes.SyncTransactionsTest do
  @moduledoc false
  use Firmowid.DataCase

  import Ash.Expr
  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures, only: [bank_account_fixture!: 2]
  import Firmowid.SentryReports

  alias AshOban.Signals.Worker
  alias Firmowid.Events
  alias Firmowid.Events.Event
  alias Firmowid.Finances
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.BankAccount.Worker.SyncTransactions
  alias Firmowid.Finances.DuplicateTransactionMatcher
  alias Firmowid.Finances.Requisition
  alias Firmowid.Finances.Transaction
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias FirmowidWeb.Assistant.Utilities.PaymentSteps

  require Ash.Query

  setup do
    user = admin_fixture()
    org_id = user.member.organization_id

    bank_account_1 =
      Ash.Seed.seed!(
        BankAccount,
        %{
          iban: "PL11111111111111111111111111",
          currency: "PLN",
          name: "Primary account",
          owner_name: "Firmowid",
          institution_id: "NEST_BANK_CORPORATE_NESBPLPW",
          institution_name: "Test Bank",
          gocardless_id: "gc-account-1"
        },
        tenant: org_id
      )

    bank_account_2 =
      Ash.Seed.seed!(
        BankAccount,
        %{
          iban: "PL22222222222222222222222222",
          currency: "PLN",
          name: "Secondary account",
          owner_name: "Firmowid",
          institution_id: "OTHER_BANK",
          institution_name: "Test Bank",
          gocardless_id: "gc-account-2"
        },
        tenant: org_id
      )

    actor = %SystemActor{org_id: org_id, role: :bank_sync}

    # The options AshOban runs the sync trigger with.
    ash_oban = [actor: user, tenant: org_id, context: %{private: %{ash_oban?: true}}]

    {:ok,
     org_id: org_id,
     user: user,
     actor: actor,
     ash_oban: ash_oban,
     bank_account_1: bank_account_1,
     bank_account_2: bank_account_2}
  end

  describe "upsert_from_sync identity" do
    test "upserts within the same bank account", ctx do
      attrs = transaction_attrs(ctx.bank_account_1.id, "gc-internal-1")

      assert {:ok, first} =
               Finances.upsert_transaction_from_sync(attrs,
                 actor: ctx.actor,
                 tenant: ctx.org_id
               )

      assert {:ok, second} =
               Finances.upsert_transaction_from_sync(
                 Map.merge(attrs, %{
                   transaction_id: "provider-2",
                   remittance_information_unstructured: "updated remittance"
                 }),
                 actor: ctx.actor,
                 tenant: ctx.org_id
               )

      query = Ash.Query.filter(Transaction, expr(bank_account_id == ^ctx.bank_account_1.id))

      persisted =
        Finances.list_transactions!(%{}, query: query, actor: ctx.actor, tenant: ctx.org_id)

      assert length(persisted) == 1
      assert first.id == second.id
      assert hd(persisted).transaction_id == "provider-2"
      assert hd(persisted).remittance_information_unstructured == "updated remittance"
    end

    test "does not collapse transactions from different bank accounts", ctx do
      attrs = transaction_attrs(ctx.bank_account_1.id, "shared-internal-id")

      assert {:ok, tx_1} =
               Finances.upsert_transaction_from_sync(attrs,
                 actor: ctx.actor,
                 tenant: ctx.org_id
               )

      assert {:ok, tx_2} =
               Finances.upsert_transaction_from_sync(
                 transaction_attrs(ctx.bank_account_2.id, "shared-internal-id"),
                 actor: ctx.actor,
                 tenant: ctx.org_id
               )

      query =
        Transaction
        |> Ash.Query.filter(expr(internal_transaction_id == "shared-internal-id"))
        |> Ash.Query.sort(:bank_account_id)

      persisted =
        Finances.list_transactions!(%{}, query: query, actor: ctx.actor, tenant: ctx.org_id)

      assert length(persisted) == 2
      assert tx_1.id != tx_2.id

      assert Enum.map(persisted, & &1.bank_account_id) == [
               ctx.bank_account_1.id,
               ctx.bank_account_2.id
             ]
    end
  end

  describe "sync replay window" do
    @tag capture_log: true
    test "preserves two independent payments when the original is still in the snapshot", ctx do
      today = Date.utc_today()

      for account <- [ctx.bank_account_1, ctx.bank_account_2] do
        account.id
        |> transaction_attrs("payment-1")
        |> Map.merge(%{
          transaction_id: "provider-payment-1",
          booking_date: today,
          value_date: today
        })
        |> Finances.upsert_transaction_from_sync!(actor: ctx.actor, tenant: ctx.org_id)
      end

      stub_booked_transactions([
        api_transaction("payment-1", today),
        api_transaction("payment-2", today)
      ])

      assert {:ok, _account} =
               ctx.bank_account_1
               |> Ash.Changeset.for_update(:sync_from_gocardless, %{}, ctx.ash_oban)
               |> Ash.update(ctx.ash_oban)

      persisted = Finances.list_transactions!(%{}, actor: ctx.actor, tenant: ctx.org_id)
      payments = Enum.filter(persisted, &(&1.bank_account_id == ctx.bank_account_1.id))

      assert Enum.sort(Enum.map(payments, & &1.internal_transaction_id)) == [
               "payment-1",
               "payment-2"
             ]

      assert Enum.reduce(payments, Decimal.new(0), &Decimal.add(Money.to_decimal(&1.amount), &2)) ==
               Decimal.new("200.00")

      assert [%{internal_transaction_id: "payment-1"}] =
               Enum.filter(persisted, &(&1.bank_account_id == ctx.bank_account_2.id))
    end

    @tag capture_log: true
    test "preserves a known identity when correcting dates outside the heuristic window", ctx do
      today = Date.utc_today()

      for {id, date} <- [{"payment-1", Date.add(today, -5)}, {"payment-2", today}] do
        ctx.bank_account_1.id
        |> transaction_attrs(id)
        |> Map.merge(%{transaction_id: "provider-#{id}", booking_date: date, value_date: date})
        |> Finances.upsert_transaction_from_sync!(actor: ctx.actor, tenant: ctx.org_id)
      end

      stub_booked_transactions([api_transaction("payment-1", today)])

      assert {:ok, _account} =
               ctx.bank_account_1
               |> Ash.Changeset.for_update(:sync_from_gocardless, %{}, ctx.ash_oban)
               |> Ash.update(ctx.ash_oban)

      dates =
        %{}
        |> Finances.list_transactions!(actor: ctx.actor, tenant: ctx.org_id)
        |> Enum.filter(&(&1.bank_account_id == ctx.bank_account_1.id))
        |> Map.new(&{&1.internal_transaction_id, {&1.transaction_id, &1.booking_date}})

      assert dates == %{
               "payment-1" => {"provider-payment-1", today},
               "payment-2" => {"provider-payment-2", today}
             }
    end

    test "canonicalizes a sparse Revolut TOPUP transaction", ctx do
      today = Date.utc_today()

      stub_booked_transactions([
        %{
          "internalTransactionId" => "revolut-topup-internal-id",
          "transactionId" => "revolut-topup-provider-id",
          "debtorName" => "Revolut Payments UAB",
          "debtorAccount" => %{"iban" => "LT123456789012345678"},
          "creditorName" => nil,
          "creditorAccount" => nil,
          "transactionAmount" => %{"amount" => "42.00", "currency" => "PLN"},
          "bookingDate" => Date.to_iso8601(today),
          "valueDate" => Date.to_iso8601(today),
          "remittanceInformationUnstructured" => nil,
          "remittanceInformationUnstructuredArray" => ["Card top up", "January balance"],
          "proprietaryBankTransactionCode" => "TOPUP"
        }
      ])

      assert {:ok, _bank_account} =
               ctx.bank_account_1
               |> Ash.Changeset.for_update(:sync_from_gocardless, %{}, ctx.ash_oban)
               |> Ash.update(ctx.ash_oban)

      persisted =
        %{}
        |> Finances.list_transactions!(actor: ctx.actor, tenant: ctx.org_id)
        |> Enum.filter(&(&1.internal_transaction_id == "revolut-topup-internal-id"))

      assert [transaction] = persisted
      assert transaction.amount == Money.new!("PLN", Decimal.new("42.00"))
      assert transaction.remittance_information_unstructured == "Card top up | January balance"

      assert {transaction.debtor_name, transaction.debtor_account} ==
               {"Revolut Payments UAB", "LT123456789012345678"}

      assert {transaction.creditor_name, transaction.creditor_account} ==
               {ctx.bank_account_1.owner_name, ctx.bank_account_1.iban}
    end

    test "imports full history on first successful sync", ctx do
      old_booking_date = Date.add(Date.utc_today(), -80)

      stub_booked_transactions([
        api_transaction("hist-1", old_booking_date),
        api_transaction("hist-2", Date.utc_today())
      ])

      assert {:ok, _bank_account} =
               ctx.bank_account_1
               |> Ash.Changeset.for_update(:sync_from_gocardless, %{}, ctx.ash_oban)
               |> Ash.update(ctx.ash_oban)

      persisted =
        %{}
        |> Finances.list_transactions!(actor: ctx.actor, tenant: ctx.org_id)
        |> Enum.filter(&(&1.bank_account_id == ctx.bank_account_1.id))

      assert Enum.sort(Enum.map(persisted, & &1.internal_transaction_id)) == ["hist-1", "hist-2"]
    end

    test "filters transactions older than dynamic replay cutoff after prior success", ctx do
      last_success_at = DateTime.shift(DateTime.utc_now(), day: -20)
      cutoff_date = Date.add(Date.utc_today(), -27)

      seed_successful_sync_event(ctx.bank_account_1, ctx.org_id, last_success_at)

      stub_booked_transactions([
        api_transaction("kept-window", cutoff_date),
        api_transaction("dropped-old", Date.add(cutoff_date, -1)),
        api_transaction("kept-cutoff", cutoff_date)
      ])

      assert {:ok, _bank_account} =
               ctx.bank_account_1
               |> Ash.Changeset.for_update(:sync_from_gocardless, %{}, ctx.ash_oban)
               |> Ash.update(ctx.ash_oban)

      persisted_ids =
        %{}
        |> Finances.list_transactions!(actor: ctx.actor, tenant: ctx.org_id)
        |> Enum.filter(&(&1.bank_account_id == ctx.bank_account_1.id))
        |> Enum.map(& &1.internal_transaction_id)
        |> Enum.sort()

      assert persisted_ids == ["kept-cutoff", "kept-window"]
    end
  end

  describe "expired requisition handling" do
    @describetag capture_log: true

    test "does not select expired connections or call the bank for an already queued job", ctx do
      requisition = seed_requisition(ctx.org_id, :expired)
      bank_account = seed_bank_account_with_requisition(ctx.org_id, requisition.id)

      candidates =
        for status <- [:accepted, :pending, :rejected] do
          parent = seed_requisition(ctx.org_id, status)

          {status,
           bank_account_fixture!(ctx.user, %{
             requisition_id: parent.id,
             gocardless_id: "synthetic-#{status}",
             institution_name: "Synthetic Bank"
           })}
        end

      ids =
        ctx.ash_oban
        |> Finances.list_bank_accounts_for_sync!()
        |> Enum.map(& &1.id)

      refute bank_account.id in ids
      assert ctx.bank_account_1.id in ids

      Enum.each(candidates, fn {status, account} ->
        assert account.id in ids == (status == :accepted)
      end)

      Req.Test.stub(:bank_data_transactions, fn _conn ->
        flunk("Expired connections must not call the bank")
      end)

      assert {:cancel, :trigger_no_longer_applies} =
               SyncTransactions.perform(%Oban.Job{
                 args: %{"primary_key" => %{"id" => bank_account.id}, "tenant" => ctx.org_id},
                 attempt: 1,
                 max_attempts: 5
               })
    end

    test "cancels instead of expiring the same requisition again", ctx do
      requisition = seed_requisition(ctx.org_id, :expired)
      bank_account = seed_bank_account_with_requisition(ctx.org_id, requisition.id)
      stub_expired_eua()

      assert {:error, error} =
               bank_account
               |> Ash.Changeset.for_update(:sync_from_gocardless, %{}, ctx.ash_oban)
               |> Ash.update(ctx.ash_oban)

      assert {:cancel, :bank_connection_expired} = AshOban.check_for_oban_return(error)
    end

    test "worker cancels an expired EUA without losing sync history or the reconnect replay window",
         ctx do
      requisition = seed_requisition(ctx.org_id, :accepted)
      bank_account = seed_bank_account_with_requisition(ctx.org_id, requisition.id)

      last_success_at =
        DateTime.utc_now() |> DateTime.shift(day: -60) |> DateTime.truncate(:second)

      seed_successful_sync_event(bank_account, ctx.org_id, last_success_at)

      assert {:ok, _} =
               BankAccount.mark_sync_failed(bank_account, ctx.ash_oban)

      stub_expired_eua()

      job = %Oban.Job{
        args: %{"primary_key" => %{"id" => bank_account.id}, "tenant" => ctx.org_id},
        attempt: 1,
        max_attempts: 5
      }

      assert {:cancel, :bank_connection_expired} =
               Oban.Testing.with_testing_mode(:manual, fn -> SyncTransactions.perform(job) end)

      assert {:ok, refreshed} =
               Finances.get_requisition(requisition.id,
                 actor: ctx.user,
                 tenant: ctx.org_id
               )

      assert refreshed.status == :expired

      assert {:ok, persisted_success_at} =
               Events.last_successful_sync_at(bank_account, actor: ctx.actor, tenant: ctx.org_id)

      assert DateTime.compare(persisted_success_at, last_success_at) == :eq

      account =
        Finances.get_bank_account!(bank_account.id,
          not_found_error?: false,
          load: [:broken?, :latest_successful_sync_at],
          authorize?: false,
          actor: ctx.user,
          tenant: ctx.org_id
        )

      assert account.broken?
      assert DateTime.compare(account.latest_successful_sync_at, last_success_at) == :eq
      assert Repo.aggregate(from(e in Event, where: e.record_id == ^bank_account.id), :count) == 2

      assert Repo.aggregate(
               from(t in Transaction, where: t.bank_account_id == ^bank_account.id),
               :count
             ) == 0

      refute_enqueued(worker: Worker, args: %{signal: "bank_account_synced"})

      assert {:cancel, :trigger_no_longer_applies} =
               SyncTransactions.perform(job)

      reconnected = seed_requisition(ctx.org_id, :accepted)

      assert {:ok, _} =
               bank_account
               |> Map.take([
                 :iban,
                 :currency,
                 :name,
                 :owner_name,
                 :institution_id,
                 :institution_name,
                 :gocardless_id
               ])
               |> Map.put(:requisition_id, reconnected.id)
               |> Finances.sync_bank_account(actor: ctx.actor, tenant: ctx.org_id)

      stub_booked_transactions([
        api_transaction("synthetic-missed", Date.add(Date.utc_today(), -30)),
        api_transaction("synthetic-recent", Date.add(Date.utc_today(), -1))
      ])

      assert {:ok, _} =
               Oban.Testing.with_testing_mode(:manual, fn -> SyncTransactions.perform(job) end)

      persisted_ids =
        Repo.all(
          from(t in Transaction,
            where: t.bank_account_id == ^bank_account.id,
            select: t.internal_transaction_id,
            order_by: t.internal_transaction_id
          )
        )

      assert persisted_ids == ["synthetic-missed", "synthetic-recent"]

      # The cost and the sales pass, which the hourly job repeats when one fails.
      assert [%{max_attempts: 1}, %{max_attempts: 1}] =
               all_enqueued(worker: Worker, args: %{signal: "bank_account_synced"})
    end

    test "reports a connection that ended before the consent, and not one that ended on time",
         ctx do
      receive_sentry_reports()
      stub_expired_eua()
      organization_id = ctx.org_id

      sync = fn access_expires_at ->
        requisition =
          ctx.org_id
          |> seed_requisition(:accepted)
          |> Ash.Seed.update!(%{access_expires_at: access_expires_at})

        bank_account = seed_bank_account_with_requisition(ctx.org_id, requisition.id)
        assert {:error, error} = BankAccount.sync_from_gocardless(bank_account, ctx.ash_oban)
        assert {:cancel, :bank_connection_expired} = AshOban.check_for_oban_return(error)

        Ash.Seed.update!(bank_account, %{
          gocardless_id: Ecto.UUID.generate(),
          iban: Ecto.UUID.generate()
        })
      end

      sync.(DateTime.shift(DateTime.utc_now(:second), minute: -1))
      sync.(nil)
      refute_received {:sentry_report, _event}

      sync.(DateTime.shift(DateTime.utc_now(:second), day: 30))

      assert_received {:sentry_report,
                       %{
                         tags: %{
                           action: :bank_sync,
                           error_kind: "connection_ended_before_consent",
                           oban_worker: "Firmowid.Finances.BankAccount.Worker.SyncTransactions",
                           organization_id: ^organization_id
                         }
                       }}
    end

    test "propagates an expiration failure instead of cancelling the job", ctx do
      requisition = seed_requisition(ctx.org_id, :rejected)
      bank_account = seed_bank_account_with_requisition(ctx.org_id, requisition.id)
      stub_expired_eua()

      assert {:error, error} =
               BankAccount.sync_from_gocardless(bank_account, ctx.ash_oban)

      assert AshOban.check_for_oban_return(error) == nil
      assert Repo.aggregate(from(e in Event, where: e.record_id == ^bank_account.id), :count) == 0

      assert {:ok, %{status: :rejected}} =
               Finances.get_requisition(requisition.id, actor: ctx.user, tenant: ctx.org_id)
    end

    test "rejects a surrounding transaction before calling the bank", ctx do
      Req.Test.stub(:bank_data_transactions, fn _conn ->
        flunk("Bank sync must not run inside a surrounding transaction")
      end)

      assert {:ok, {:error, error}} =
               Repo.transaction(fn ->
                 BankAccount.sync_from_gocardless(ctx.bank_account_1, ctx.ash_oban)
               end)

      assert Exception.message(error) =~ "Bank sync must run outside an existing transaction"
      assert AshOban.check_for_oban_return(error) == nil

      assert Repo.aggregate(
               from(e in Event, where: e.record_id == ^ctx.bank_account_1.id),
               :count
             ) == 0
    end

    test "cancels an expired EUA without a parent requisition", ctx do
      stub_expired_eua()

      assert {:error, error} =
               ctx.bank_account_1
               |> Ash.Changeset.for_update(:sync_from_gocardless, %{}, ctx.ash_oban)
               |> Ash.update(ctx.ash_oban)

      assert {:cancel, :bank_connection_expired} = AshOban.check_for_oban_return(error)

      assert Repo.aggregate(
               from(e in Event, where: e.record_id == ^ctx.bank_account_1.id),
               :count
             ) == 0
    end

    test "expires the connection when GoCardless no longer knows its requisition", ctx do
      requisition = seed_requisition(ctx.org_id, :accepted)
      bank_account = seed_bank_account_with_requisition(ctx.org_id, requisition.id)

      for stub <- [:bank_data_transactions, :bank_data_requisition, :bank_data_account] do
        Req.Test.stub(stub, fn conn ->
          conn
          |> Plug.Conn.put_status(404)
          |> Req.Test.json(%{summary: "Not found.", status_code: 404})
        end)
      end

      job = %Oban.Job{
        args: %{"primary_key" => %{"id" => bank_account.id}, "tenant" => ctx.org_id},
        attempt: 1,
        max_attempts: 5
      }

      assert {:cancel, :bank_connection_expired} =
               Oban.Testing.with_testing_mode(:manual, fn -> SyncTransactions.perform(job) end)

      assert {:ok, %{status: :expired}} =
               Finances.get_requisition(requisition.id, actor: ctx.user, tenant: ctx.org_id)
    end
  end

  describe "daily limit" do
    test "waits for the moment GoCardless names instead of failing the sync", ctx do
      requisition = seed_requisition(ctx.org_id, :accepted)
      bank_account = seed_bank_account_with_requisition(ctx.org_id, requisition.id)

      Req.Test.stub(:bank_data_transactions, fn conn ->
        conn
        |> Plug.Conn.put_status(429)
        |> Req.Test.json(%{
          summary: "Rate limit exceeded",
          detail: "Please try again in 7200 seconds"
        })
      end)

      job = %Oban.Job{
        args: %{"primary_key" => %{"id" => bank_account.id}, "tenant" => ctx.org_id},
        attempt: 5,
        max_attempts: 5
      }

      capture_log(fn ->
        assert {:snooze, snooze_for} =
                 Oban.Testing.with_testing_mode(:manual, fn -> SyncTransactions.perform(job) end)

        assert_in_delta snooze_for, 7200, 5
      end)

      limited =
        Finances.get_bank_account!(bank_account.id,
          actor: ctx.user,
          tenant: ctx.org_id,
          load: [:sync_stopped?]
        )

      assert_in_delta DateTime.diff(limited.sync_limited_until, DateTime.utc_now()), 7200, 5
      refute limited.sync_stopped?
    end

    test "stores the limit a successful sync used up", ctx do
      Req.Test.stub(:bank_data_transactions, fn conn ->
        conn
        |> Plug.Conn.put_resp_header("http_x_ratelimit_account_success_remaining", "0")
        |> Plug.Conn.put_resp_header("http_x_ratelimit_account_success_reset", "3600")
        |> Req.Test.json(%{transactions: %{booked: [], pending: []}})
      end)

      assert {:ok, _} =
               ctx.bank_account_1
               |> Ash.Changeset.for_update(:sync_from_gocardless, %{}, ctx.ash_oban)
               |> Ash.update()

      limited =
        Finances.get_bank_account!(ctx.bank_account_1.id, actor: ctx.user, tenant: ctx.org_id)

      assert_in_delta DateTime.diff(limited.sync_limited_until, DateTime.utc_now()), 3600, 5
    end
  end

  describe "transfers the bank has not booked yet" do
    test "one is expected until the bank books it, and the booked one is left to be matched",
         ctx do
      stub_transactions([], [api_pending("-369.00", %{"creditorName" => "Acme Sp. z o.o."})])
      sync!(ctx, ctx.bank_account_1)

      today = Date.utc_today()

      assert [expected] = expected_transactions(ctx)

      assert %{date: ^today, description: "FV 1/2026", counterparty_name: "Acme Sp. z o.o."} =
               expected

      assert Money.equal?(expected.amount, Money.new!(:PLN, "-369.00"))
      assert account_transactions(ctx, ctx.bank_account_1) == []

      # Neither the inbox nor matching sees it as a payment to wait for.
      assert expected_transactions(ctx, %{pending_at_bank: false}) == []

      stub_transactions([api_transaction("booked-1", today)], [])
      sync!(ctx, ctx.bank_account_1)

      assert expected_transactions(ctx) == []
      assert [%{id: id}] = account_transactions(ctx, ctx.bank_account_1)

      assert %{reconciliation_status: :pending} =
               Finances.get_transaction!(id,
                 actor: ctx.user,
                 tenant: ctx.org_id,
                 load: [:reconciliation_status]
               )
    end

    test "one the bank withdrew disappears, and those of another account and of a person stay",
         ctx do
      Finances.create_manual_expected_transaction!(
        %{date: Date.utc_today(), amount: Money.new!(:PLN, "-50.00"), description: "Czynsz"},
        actor: ctx.user,
        tenant: ctx.org_id
      )

      stub_transactions([], [api_pending("-10.00")])
      sync!(ctx, ctx.bank_account_1)
      sync!(ctx, ctx.bank_account_2)
      assert length(expected_transactions(ctx)) == 3

      # A bank without such a list sends none.
      Req.Test.stub(:bank_data_transactions, &Req.Test.json(&1, %{transactions: %{booked: []}}))
      sync!(ctx, ctx.bank_account_1)

      assert ctx |> expected_transactions() |> Enum.map(& &1.bank_account_id) |> Enum.sort() ==
               Enum.sort([nil, ctx.bank_account_2.id])
    end

    test "two equal ones stay two, also when synchronized again and once one of them is booked",
         ctx do
      today = Date.utc_today()
      twin = api_pending("-100.00")

      stub_transactions([], [twin, twin])
      sync!(ctx, ctx.bank_account_1)
      sync!(ctx, ctx.bank_account_1)
      assert length(expected_transactions(ctx)) == 2

      stub_transactions([api_transaction("booked-1", today)], [twin])
      sync!(ctx, ctx.bank_account_1)
      assert length(expected_transactions(ctx)) == 1
      assert length(account_transactions(ctx, ctx.bank_account_1)) == 1
    end

    test "one the bank sends as booked too is not listed twice, unlike another amount under its id",
         ctx do
      stub_transactions(
        [api_booking("booked-1", "bank-1")],
        [
          api_pending("100.00", %{"transactionId" => "bank-1"}),
          api_pending("-2.50", %{"transactionId" => "bank-1"})
        ]
      )

      sync!(ctx, ctx.bank_account_1)

      assert [fee] = expected_transactions(ctx)
      assert Money.equal?(fee.amount, Money.new!(:PLN, "-2.50"))
      assert length(account_transactions(ctx, ctx.bank_account_1)) == 1
    end

    test "one without a title, party and date is listed too", ctx do
      stub_transactions([], [
        %{"transactionAmount" => %{"amount" => "25.00", "currency" => "PLN"}}
      ])

      sync!(ctx, ctx.bank_account_1)

      assert [
               %{
                 description: "Bez tytułu",
                 counterparty_name: "Transakcja bankowa",
                 date: %Date{}
               } = expected
             ] =
               expected_transactions(ctx)

      assert Money.equal?(expected.amount, Money.new!(:PLN, "25.00"))
    end

    @tag capture_log: true
    test "a failed synchronization removes none", ctx do
      stub_transactions([], [api_pending("-10.00")])
      sync!(ctx, ctx.bank_account_1)

      Req.Test.stub(:bank_data_transactions, &Plug.Conn.send_resp(&1, 403, "{}"))
      assert {:error, _error} = BankAccount.sync_from_gocardless(ctx.bank_account_1, ctx.ash_oban)

      assert length(expected_transactions(ctx)) == 1
    end

    test "nobody changes, deletes or fulfils one", ctx do
      stub_transactions([api_transaction("booked-1", Date.utc_today())], [api_pending("-10.00")])
      sync!(ctx, ctx.bank_account_1)

      [expected] = expected_transactions(ctx)
      [transaction] = account_transactions(ctx, ctx.bank_account_1)
      opts = [actor: ctx.user, tenant: ctx.org_id]

      for result <- [
            Finances.update_manual_expected_transaction(expected, %{date: ~D[2026-01-01]}, opts),
            Finances.update_manual_expected_transaction(
              expected,
              %{description: "Inny opis"},
              opts
            ),
            Finances.destroy_manual_expected_transaction(expected, opts),
            Finances.connect_expected_transaction_transactions(expected, [transaction.id], opts)
          ] do
        assert {:error, %Ash.Error.Invalid{} = error} = result

        assert [%{message: "The bank has not booked this transaction yet" <> _rest}] =
                 error.errors
      end

      # The assistant's card says so before anyone approves it.
      call = %{
        name: "connect_expected_transaction_transactions",
        arguments: %{"id" => expected.id, "input" => %{"transaction_ids" => [transaction.id]}}
      }

      assert [%{step: {:error, "The bank has not booked this transaction yet" <> _rest}}] =
               PaymentSteps.follow([call], Scope.new!(ctx.user, ctx.org_id))
    end
  end

  describe "fallback dedupe" do
    test "dedupes sparse legacy own-side fields against completed parser fields", ctx do
      previous_sync_at = DateTime.shift(DateTime.utc_now(), day: -10)
      seed_successful_sync_event(ctx.bank_account_1, ctx.org_id, previous_sync_at)

      assert {:ok, existing_transaction} =
               ctx.bank_account_1.id
               |> transaction_attrs("legacy-internal-id")
               |> Map.merge(%{
                 transaction_id: "legacy-provider-id",
                 creditor_name: "N/A",
                 creditor_account: "N/A",
                 booking_date: Date.utc_today(),
                 value_date: Date.utc_today(),
                 remittance_information_unstructured: "legacy remittance"
               })
               |> Finances.upsert_transaction_from_sync(
                 actor: ctx.actor,
                 tenant: ctx.org_id
               )

      today = Date.utc_today()

      stub_booked_transactions([
        %{
          "internalTransactionId" => "current-internal-id",
          "transactionId" => "current-provider-id",
          "debtorName" => "Example Debtor",
          "debtorAccount" => %{"iban" => "PL001"},
          "creditorName" => ctx.bank_account_1.owner_name,
          "creditorAccount" => %{"iban" => ctx.bank_account_1.iban},
          "transactionAmount" => %{"amount" => "100.00", "currency" => "PLN"},
          "bookingDate" => Date.to_iso8601(today),
          "valueDate" => Date.to_iso8601(today),
          "remittanceInformationUnstructured" => "legacy remittance"
        }
      ])

      assert {:ok, _bank_account} =
               ctx.bank_account_1
               |> Ash.Changeset.for_update(:sync_from_gocardless, %{}, ctx.ash_oban)
               |> Ash.update(ctx.ash_oban)

      persisted =
        %{}
        |> Finances.list_transactions!(actor: ctx.actor, tenant: ctx.org_id)
        |> Enum.filter(&(&1.bank_account_id == ctx.bank_account_1.id))

      assert [transaction] = persisted
      assert transaction.id == existing_transaction.id
      assert transaction.internal_transaction_id == "legacy-internal-id"
    end

    test "uses account-aware buckets for contradictory positive-signed expenses", ctx do
      previous_sync_at = DateTime.shift(DateTime.utc_now(), day: -10)
      seed_successful_sync_event(ctx.bank_account_1, ctx.org_id, previous_sync_at)

      assert {:ok, existing_transaction} =
               ctx.bank_account_1.id
               |> transaction_attrs("legacy-expense-id")
               |> Map.merge(%{
                 transaction_id: "legacy-provider-id",
                 debtor_name: "Legacy own name",
                 debtor_account: ctx.bank_account_1.iban,
                 creditor_name: "External creditor",
                 creditor_account: "PL999",
                 booking_date: Date.utc_today(),
                 value_date: Date.utc_today(),
                 remittance_information_unstructured: "expense remittance"
               })
               |> Finances.upsert_transaction_from_sync(
                 actor: ctx.actor,
                 tenant: ctx.org_id
               )

      today = Date.utc_today()

      stub_booked_transactions([
        %{
          "internalTransactionId" => "incoming-expense-id",
          "transactionId" => "incoming-provider-id",
          "debtorName" => "Provider own name",
          "debtorAccount" => %{"iban" => ctx.bank_account_1.iban},
          "creditorName" => "External creditor",
          "creditorAccount" => %{"iban" => "PL999"},
          "transactionAmount" => %{"amount" => "100.00", "currency" => "PLN"},
          "bookingDate" => Date.to_iso8601(today),
          "valueDate" => Date.to_iso8601(today),
          "remittanceInformationUnstructured" => "expense remittance"
        }
      ])

      assert {:ok, _bank_account} =
               ctx.bank_account_1
               |> Ash.Changeset.for_update(:sync_from_gocardless, %{}, ctx.ash_oban)
               |> Ash.update(ctx.ash_oban)

      persisted =
        %{}
        |> Finances.list_transactions!(actor: ctx.actor, tenant: ctx.org_id)
        |> Enum.filter(&(&1.bank_account_id == ctx.bank_account_1.id))

      assert [transaction] = persisted
      assert transaction.id == existing_transaction.id
      assert transaction.internal_transaction_id == "legacy-expense-id"
      assert transaction.transaction_id == "legacy-provider-id"
    end

    test "merges changed provider ids when remittance differs by payer prefix and dates align across booking/value pairs",
         ctx do
      previous_sync_at = DateTime.shift(DateTime.utc_now(), day: -10)
      seed_successful_sync_event(ctx.bank_account_1, ctx.org_id, previous_sync_at)

      assert {:ok, existing_transaction} =
               ctx.bank_account_1.id
               |> transaction_attrs("original-internal-id")
               |> Map.merge(%{
                 transaction_id: "original-provider-id",
                 booking_date: ~D[2026-04-20],
                 value_date: ~D[2026-04-20],
                 remittance_information_unstructured: "Usługi informatyczne Faktura 07/02/2026"
               })
               |> Finances.upsert_transaction_from_sync(
                 actor: ctx.actor,
                 tenant: ctx.org_id
               )

      stub_booked_transactions([
        %{
          "internalTransactionId" => "changed-internal-id",
          "transactionId" => "changed-provider-id",
          "debtorName" => "Example Debtor",
          "debtorAccount" => %{"iban" => "PL001"},
          "creditorName" => "Example Creditor",
          "creditorAccount" => %{"iban" => "PL002"},
          "transactionAmount" => %{"amount" => "100.00", "currency" => "PLN"},
          "bookingDate" => "2026-04-21",
          "valueDate" => "2026-04-20",
          "remittanceInformationUnstructured" => "PRZYKŁADOWY NADAWCA, Usługi informatyczne Faktura 07/02/2026"
        }
      ])

      assert {:ok, _bank_account} =
               ctx.bank_account_1
               |> Ash.Changeset.for_update(:sync_from_gocardless, %{}, ctx.ash_oban)
               |> Ash.update(ctx.ash_oban)

      persisted =
        %{}
        |> Finances.list_transactions!(actor: ctx.actor, tenant: ctx.org_id)
        |> Enum.filter(&(&1.bank_account_id == ctx.bank_account_1.id))

      assert length(persisted) == 1
      assert hd(persisted).id == existing_transaction.id
      assert hd(persisted).internal_transaction_id == "original-internal-id"
    end

    test "keeps first transaction when multiple incoming rows collapse to the same existing identity",
         ctx do
      previous_sync_at = DateTime.shift(DateTime.utc_now(), day: -10)
      seed_successful_sync_event(ctx.bank_account_1, ctx.org_id, previous_sync_at)

      assert {:ok, existing_transaction} =
               ctx.bank_account_1.id
               |> transaction_attrs("original-internal-id")
               |> Map.merge(%{
                 transaction_id: "original-provider-id",
                 booking_date: ~D[2026-04-20],
                 value_date: ~D[2026-04-20],
                 remittance_information_unstructured: "Usługi informatyczne Faktura 07/02/2026"
               })
               |> Finances.upsert_transaction_from_sync(
                 actor: ctx.actor,
                 tenant: ctx.org_id
               )

      stub_booked_transactions([
        %{
          "internalTransactionId" => "changed-internal-id-1",
          "transactionId" => "changed-provider-id-1",
          "debtorName" => "Example Debtor",
          "debtorAccount" => %{"iban" => "PL001"},
          "creditorName" => "Example Creditor",
          "creditorAccount" => %{"iban" => "PL002"},
          "transactionAmount" => %{"amount" => "100.00", "currency" => "PLN"},
          "bookingDate" => "2026-04-21",
          "valueDate" => "2026-04-20",
          "remittanceInformationUnstructured" => "PRZYKŁADOWY NADAWCA, Usługi informatyczne Faktura 07/02/2026"
        },
        %{
          "internalTransactionId" => "changed-internal-id-2",
          "transactionId" => "changed-provider-id-2",
          "debtorName" => "Example Debtor",
          "debtorAccount" => %{"iban" => "PL001"},
          "creditorName" => "Example Creditor",
          "creditorAccount" => %{"iban" => "PL002"},
          "transactionAmount" => %{"amount" => "100.00", "currency" => "PLN"},
          "bookingDate" => "2026-04-21",
          "valueDate" => "2026-04-20",
          "remittanceInformationUnstructured" => "PRZYKŁADOWY NADAWCA, Usługi informatyczne Faktura 07/02/2026"
        }
      ])

      assert {:ok, _bank_account} =
               ctx.bank_account_1
               |> Ash.Changeset.for_update(:sync_from_gocardless, %{}, ctx.ash_oban)
               |> Ash.update(ctx.ash_oban)

      persisted =
        %{}
        |> Finances.list_transactions!(actor: ctx.actor, tenant: ctx.org_id)
        |> Enum.filter(&(&1.bank_account_id == ctx.bank_account_1.id))

      assert length(persisted) == 1
      assert hd(persisted).id == existing_transaction.id
      assert hd(persisted).internal_transaction_id == "original-internal-id"
      assert hd(persisted).transaction_id == "original-provider-id"
    end

    test "prefers the exact-date duplicate candidate when repeated transactions create ambiguous matches" do
      older_transaction = %{
        booking_date: ~D[2026-04-22],
        value_date: ~D[2026-04-22],
        internal_transaction_id: "older-internal-id",
        amount: Money.new!("EUR", Decimal.new("-35.56")),
        debtor_name: "N/A",
        debtor_account: "N/A",
        creditor_name: "Liam Brown",
        creditor_account: "GB49BARC20040478743951",
        remittance_information_unstructured: "Water invoice #5678"
      }

      exact_date_transaction = %{
        booking_date: ~D[2026-04-23],
        value_date: ~D[2026-04-23],
        internal_transaction_id: "exact-date-internal-id",
        amount: Money.new!("EUR", Decimal.new("-35.56")),
        debtor_name: "N/A",
        debtor_account: "N/A",
        creditor_name: "Liam Brown",
        creditor_account: "GB49BARC20040478743951",
        remittance_information_unstructured: "Water invoice #5678"
      }

      incoming_transaction = %{
        booking_date: "2026-04-23",
        value_date: "2026-04-23",
        internal_transaction_id: "changed-internal-id",
        amount: Money.new!("EUR", Decimal.new("-35.56")),
        debtor_name: "N/A",
        debtor_account: "N/A",
        creditor_name: "Liam Brown",
        creditor_account: "GB49BARC20040478743951",
        remittance_information_unstructured: "Water invoice #5678"
      }

      assert DuplicateTransactionMatcher.unique_match(
               incoming_transaction,
               [older_transaction, exact_date_transaction]
             ) == exact_date_transaction
    end
  end

  describe "transaction_id dedupe" do
    @describetag capture_log: true

    test "matches a booking re-sent under a new internal id by its transaction_id", ctx do
      existing = seed_booking(ctx, ctx.bank_account_2, "old-internal-id", "bank-tx-1")

      stub_booked_transactions([
        "new-internal-id"
        |> api_booking("bank-tx-1")
        |> Map.merge(%{
          "debtorName" => "N/A",
          "remittanceInformationUnstructured" => nil,
          "remittanceInformationUnstructuredArray" => ["initial remittance", "extra line"]
        })
      ])

      sync!(ctx, ctx.bank_account_2)

      assert [transaction] = account_transactions(ctx, ctx.bank_account_2)
      assert transaction.id == existing.id
      assert transaction.internal_transaction_id == "old-internal-id"
      assert transaction.debtor_name == "N/A"
    end

    test "keeps two identical payments with different transaction_ids apart", ctx do
      existing = seed_booking(ctx, ctx.bank_account_2, "old-internal-id", "bank-tx-1")

      stub_booked_transactions([
        api_booking("new-internal-id-1", "bank-tx-1"),
        api_booking("new-internal-id-2", "bank-tx-2")
      ])

      sync!(ctx, ctx.bank_account_2)

      assert ctx
             |> account_transactions(ctx.bank_account_2)
             |> Map.new(&{&1.internal_transaction_id, {&1.id, &1.transaction_id}}) == %{
               "old-internal-id" => {existing.id, "bank-tx-1"},
               "new-internal-id-2" => {account_transaction_id(ctx, "new-internal-id-2"), "bank-tx-2"}
             }
    end

    test "does not merge a booking with the same transaction_id and a different amount", ctx do
      seed_booking(ctx, ctx.bank_account_2, "old-internal-id", "bank-tx-1")

      stub_booked_transactions([
        "new-internal-id"
        |> api_booking("bank-tx-1")
        |> Map.put("transactionAmount", %{"amount" => "150.00", "currency" => "PLN"})
      ])

      sync!(ctx, ctx.bank_account_2)

      assert account_internal_ids(ctx, ctx.bank_account_2) == [
               "new-internal-id",
               "old-internal-id"
             ]
    end

    test "does not merge by transaction_id while the stored internal id is still in the snapshot",
         ctx do
      seed_booking(ctx, ctx.bank_account_2, "internal-id-1", "bank-tx-1")

      stub_booked_transactions([
        api_booking("internal-id-1", "bank-tx-1"),
        "internal-id-2"
        |> api_booking("bank-tx-1")
        |> Map.put("remittanceInformationUnstructured", "other remittance")
      ])

      sync!(ctx, ctx.bank_account_2)

      assert account_internal_ids(ctx, ctx.bank_account_2) == ["internal-id-1", "internal-id-2"]
    end

    test "does not match by transaction_id for GoCardless sandbox institutions", ctx do
      sandbox_account =
        Ash.Seed.seed!(
          BankAccount,
          %{
            iban: "PL44444444444444444444444444",
            currency: "PLN",
            name: "Sandbox account",
            owner_name: "Firmowid",
            institution_id: "SANDBOXFINANCE_SFIN0000",
            institution_name: "Sandbox Finance",
            gocardless_id: "gc-sandbox-account"
          },
          tenant: ctx.org_id
        )

      seed_booking(ctx, sandbox_account, "old-internal-id", "batch-1")

      stub_booked_transactions([
        "new-internal-id"
        |> api_booking("batch-1")
        |> Map.put("remittanceInformationUnstructured", "other remittance")
      ])

      log = capture_log(fn -> sync!(ctx, sandbox_account) end)

      assert account_internal_ids(ctx, sandbox_account) == [
               "new-internal-id",
               "old-internal-id"
             ]

      refute log =~ "sharing a bank transaction_id"
    end

    # Dates compared as plain structs order by day of month, which once narrowed the candidate
    # window of a snapshot crossing a month to nothing.
    for {path, incoming_transaction_id, changes} <- [
          {"transaction_id", "bank-tx-1", %{"remittanceInformationUnstructured" => "other remittance"}},
          {"heuristic", "bank-tx-2", %{}}
        ] do
      test "matches a stored row by #{path} when the snapshot crosses a month boundary", ctx do
        existing =
          seed_booking(ctx, ctx.bank_account_2, "old-internal-id", "bank-tx-1", ~D[2026-12-03])

        stub_booked_transactions([
          "other-1"
          |> api_booking("bank-tx-3", ~D[2026-11-30])
          |> Map.put("transactionAmount", %{"amount" => "10.00", "currency" => "PLN"}),
          "new-internal-id"
          |> api_booking(unquote(incoming_transaction_id), ~D[2026-12-03])
          |> Map.merge(unquote(Macro.escape(changes))),
          "other-2"
          |> api_booking("bank-tx-4", ~D[2026-12-10])
          |> Map.put("transactionAmount", %{"amount" => "20.00", "currency" => "PLN"})
        ])

        sync!(ctx, ctx.bank_account_2)

        assert account_internal_ids(ctx, ctx.bank_account_2) == [
                 "old-internal-id",
                 "other-1",
                 "other-2"
               ]

        assert account_transaction_id(ctx, "old-internal-id") == existing.id
      end
    end

    test "reports rows sharing a transaction_id after the sync", ctx do
      first = seed_booking(ctx, ctx.bank_account_2, "internal-id-1", "bank-tx-1")
      second = seed_booking(ctx, ctx.bank_account_2, "internal-id-2", "bank-tx-1")

      stub_booked_transactions([
        api_booking("internal-id-1", "bank-tx-1"),
        api_booking("internal-id-2", "bank-tx-1")
      ])

      log = capture_log(fn -> sync!(ctx, ctx.bank_account_2) end)

      assert log =~
               "Transactions sharing a bank transaction_id for bank account #{ctx.bank_account_2.id}"

      assert log =~ first.id
      assert log =~ second.id
    end
  end

  defp seed_booking(ctx, bank_account, internal_transaction_id, transaction_id, date \\ Date.utc_today()) do
    bank_account.id
    |> transaction_attrs(internal_transaction_id)
    |> Map.merge(%{transaction_id: transaction_id, booking_date: date, value_date: date})
    |> Finances.upsert_transaction_from_sync!(actor: ctx.actor, tenant: ctx.org_id)
  end

  defp api_booking(internal_transaction_id, transaction_id, date \\ Date.utc_today()) do
    internal_transaction_id
    |> api_transaction(date)
    |> Map.put("transactionId", transaction_id)
  end

  defp sync!(ctx, bank_account) do
    assert {:ok, _bank_account} = BankAccount.sync_from_gocardless(bank_account, ctx.ash_oban)
  end

  defp account_transactions(ctx, bank_account) do
    %{}
    |> Finances.list_transactions!(actor: ctx.actor, tenant: ctx.org_id)
    |> Enum.filter(&(&1.bank_account_id == bank_account.id))
  end

  defp account_internal_ids(ctx, bank_account) do
    ctx
    |> account_transactions(bank_account)
    |> Enum.map(& &1.internal_transaction_id)
    |> Enum.sort()
  end

  defp account_transaction_id(ctx, internal_transaction_id) do
    ctx
    |> account_transactions(ctx.bank_account_2)
    |> Enum.find(&(&1.internal_transaction_id == internal_transaction_id))
    |> Map.fetch!(:id)
  end

  defp transaction_attrs(bank_account_id, internal_transaction_id) do
    %{
      bank_account_id: bank_account_id,
      internal_transaction_id: internal_transaction_id,
      transaction_id: "provider-1",
      debtor_name: "Example Debtor",
      debtor_account: "PL001",
      creditor_name: "Example Creditor",
      creditor_account: "PL002",
      amount: Money.new!("PLN", Decimal.new("100.00")),
      booking_date: ~D[2026-04-23],
      value_date: ~D[2026-04-23],
      remittance_information_unstructured: "initial remittance"
    }
  end

  defp api_transaction(internal_transaction_id, booking_date, value_date \\ :same_as_booking) do
    value_date = if value_date == :same_as_booking, do: booking_date, else: value_date

    %{
      "internalTransactionId" => internal_transaction_id,
      "transactionId" => "provider-#{internal_transaction_id}",
      "debtorName" => "Example Debtor",
      "debtorAccount" => %{"iban" => "PL001"},
      "creditorName" => "Example Creditor",
      "creditorAccount" => %{"iban" => "PL002"},
      "transactionAmount" => %{"amount" => "100.00", "currency" => "PLN"},
      "bookingDate" => booking_date && Date.to_iso8601(booking_date),
      "valueDate" => value_date && Date.to_iso8601(value_date),
      "remittanceInformationUnstructured" => "initial remittance"
    }
  end

  # What a bank typically knows before it books an outgoing transfer: no identifier.
  defp api_pending(amount, attrs \\ %{}) do
    Map.merge(
      %{
        "transactionAmount" => %{"amount" => amount, "currency" => "PLN"},
        "valueDate" => Date.to_iso8601(Date.utc_today()),
        "remittanceInformationUnstructured" => "FV 1/2026"
      },
      attrs
    )
  end

  defp expected_transactions(ctx, args \\ %{}),
    do: Finances.list_expected_transactions!(args, actor: ctx.user, tenant: ctx.org_id)

  defp stub_booked_transactions(booked_transactions), do: stub_transactions(booked_transactions, [])

  defp stub_transactions(booked, pending) do
    Req.Test.stub(:bank_data_transactions, fn conn ->
      Req.Test.json(conn, %{transactions: %{booked: booked, pending: pending}})
    end)
  end

  defp stub_expired_eua do
    Req.Test.stub(:bank_data_transactions, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(
        401,
        Jason.encode!(%{
          summary: "End User Agreement (EUA) abc123 has expired",
          detail: "EUA was valid for 90 days",
          status_code: 401
        })
      )
    end)
  end

  defp seed_requisition(org_id, status) do
    Ash.Seed.seed!(
      Requisition,
      %{
        id: Ecto.UUID.generate(),
        status: status
      },
      tenant: org_id
    )
  end

  defp seed_bank_account_with_requisition(org_id, requisition_id) do
    Ash.Seed.seed!(
      BankAccount,
      %{
        iban: "PL33333333333333333333333333",
        currency: "PLN",
        name: "Requisition account",
        owner_name: "Firmowid",
        institution_id: "NEST_BANK_CORPORATE_NESBPLPW",
        institution_name: "Test Bank",
        gocardless_id: "gc-account-with-requisition",
        requisition_id: requisition_id
      },
      tenant: org_id
    )
  end

  defp seed_successful_sync_event(bank_account, org_id, occurred_at) do
    Ash.Seed.seed!(
      Event,
      %{
        organization_id: org_id,
        record_id: bank_account.id,
        resource: BankAccount,
        action: :sync_from_gocardless,
        action_type: :update,
        occurred_at: occurred_at,
        metadata: %{},
        data: %{},
        changed_attributes: %{},
        version: 1
      },
      tenant: org_id
    )
  end
end
