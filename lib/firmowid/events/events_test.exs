defmodule Firmowid.EventsTest do
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures

  alias Firmowid.Events
  alias Firmowid.Events.Event
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Invoicing.CostInvoice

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
        |> Events.list_events!(scope: Firmowid.Scope.new!(user, org_id))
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
        Enum.map(Events.read_events!(scope: Firmowid.Scope.new!(user, org_id)), & &1.id)
      end

      assert Enum.sort(read.(admin)) == Enum.sort([match.id, sync.id])
      assert read.(invoicing) == [match.id]
      assert read.(accountant) == [match.id]
      assert read.(employee) == []
    end
  end
end
