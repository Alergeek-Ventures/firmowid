defmodule Firmowid.EventsTest do
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Events
  alias Firmowid.Events.Event
  alias Firmowid.Finances
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  describe "list_events" do
    test "the roles that read transactions see only the events that connect invoices and transactions" do
      admin = admin_fixture()
      org_id = admin.member.organization_id

      seed = fn organization_id, resource, action ->
        Ash.Seed.seed!(
          Event,
          %{
            organization_id: organization_id,
            record_id: Ash.UUIDv7.generate(),
            resource: resource,
            action: action,
            action_type: :update,
            metadata: %{},
            data: %{},
            changed_attributes: %{},
            version: 1
          },
          tenant: organization_id
        )
      end

      match = seed.(org_id, CostInvoice, :connect_transactions)
      sync = seed.(org_id, BankAccount, :sync_from_gocardless)
      foreign = seed.(admin_fixture().member.organization_id, CostInvoice, :connect_transactions)

      list = fn user, event, resource, action ->
        %{record_ids: [event.record_id], resource: resource, actions: [action]}
        |> Events.list_events!(scope: Scope.new!(user, org_id))
        |> Enum.map(& &1.id)
      end

      invoicing = user_in_org_fixture(org_id, %{role: :invoicing})
      accountant = user_in_org_fixture(org_id, %{role: :accountant})
      employee = user_in_org_fixture(org_id, %{role: :employee})

      for user <- [admin, invoicing, accountant] do
        assert list.(user, match, CostInvoice, :connect_transactions) == [match.id]
      end

      assert list.(employee, match, CostInvoice, :connect_transactions) == []
      assert list.(admin, foreign, CostInvoice, :connect_transactions) == []

      # The bank synchronizations stay with the administrators.
      assert list.(admin, sync, BankAccount, :sync_from_gocardless) == [sync.id]
      assert list.(invoicing, sync, BankAccount, :sync_from_gocardless) == []
      assert list.(accountant, sync, BankAccount, :sync_from_gocardless) == []

      # Reading the log without naming the records follows the same rule.
      read = fn user ->
        Enum.map(Events.read_events!(scope: Scope.new!(user, org_id)), & &1.id)
      end

      assert Enum.sort(read.(admin)) == Enum.sort([match.id, sync.id])
      assert read.(invoicing) == [match.id]
      assert read.(accountant) == [match.id]
      assert read.(employee) == []
    end

    test "links of expected payments tell who made them, and matching reads only those a person undid" do
      admin = admin_fixture()
      org_id = admin.member.organization_id
      scope = Scope.new!(admin, org_id)
      account = bank_account_fixture_for_organization!(org_id)

      expected =
        Finances.create_expected_transaction!(
          %{date: ~D[2026-11-20], amount: Money.new!(:PLN, "-1200.00"), description: "Czynsz"},
          scope: scope
        )

      [by_person, by_caller] =
        for _transfer <- 1..2 do
          Ash.Seed.seed!(Transaction, %{
            organization_id: org_id,
            bank_account_id: account.id,
            amount: Money.new!(:PLN, "-600.00"),
            booking_date: ~D[2026-11-20],
            value_date: ~D[2026-11-20]
          })
        end

      Finances.connect_expected_transaction_transactions!(expected, [by_person.id], scope: scope)

      Finances.connect_expected_transaction_transactions!(expected, [by_caller.id],
        scope: scope,
        context: %{ash_events_metadata: %{source: :auto_match}}
      )

      Finances.disconnect_expected_transaction_transactions!(expected, [by_person.id], scope: scope)

      events = fn scope ->
        %{
          record_ids: [expected.id],
          resource: ExpectedTransaction,
          actions: [:connect_transactions, :disconnect_transactions]
        }
        |> Events.list_events!(scope: scope)
        |> Enum.map(&{&1.action, &1.data["transaction_ids"], &1.metadata["source"], &1.metadata["matched_by"]})
        |> Enum.sort()
      end

      undone = {:disconnect_transactions, [by_person.id], "manual", admin.id}

      assert events.(scope) ==
               Enum.sort([
                 {:connect_transactions, [by_person.id], "manual", admin.id},
                 {:connect_transactions, [by_caller.id], "auto_match", nil},
                 undone
               ])

      matcher = %Scope{
        actor: %SystemActor{org_id: org_id, role: :invoice_matcher},
        tenant: org_id
      }

      assert events.(matcher) == [undone]
      assert %{transaction_ids: refused} = Refusals.expected(matcher)
      assert refused == MapSet.new([by_person.id])

      employee = Scope.new!(user_in_org_fixture(org_id, %{role: :employee}), org_id)
      assert events.(employee) == []
      assert Events.list_undone_fulfilments!(scope: employee) == []
    end
  end
end
