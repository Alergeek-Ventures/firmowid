defmodule Firmowid.Core.CompanyBriefTest do
  @moduledoc """
  What the brief tells whom: the inbox of the person's own company and role, without what the
  company put aside, the records new since a day and no account numbers.
  """
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.AiTools
  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.Core
  alias Firmowid.Core.Member
  alias Firmowid.Events.Event
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.Timetracker.LeaveRequest
  alias FirmowidWeb.Inbox.Utilities.CompanyQueue

  @account "PL61109010140000071219812874"

  setup do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    tenant = owner.member.organization_id

    %{
      tenant: tenant,
      admin: Scope.new!(owner, tenant),
      accountant: tenant |> user_in_org_fixture(%{role: :accountant}) |> Scope.new!(tenant)
    }
  end

  test "an admin and an accountant get their own part of the inbox, without what was put aside",
       context do
    %{tenant: tenant, admin: admin, accountant: accountant} = context
    overdue = seed_cost_invoice(tenant, %{invoice_identifier: "FV/7"})
    put_aside = seed_cost_invoice(tenant, %{invoice_identifier: "FV/8"})
    Core.snooze_inbox_item!("overdue-cost-#{put_aside.id}", 7, scope: admin)
    seed_leave(tenant)

    brief = brief(admin)
    rows = Enum.flat_map(brief["waiting"], & &1["first"])

    assert %{"who" => "Acme Sp. z o.o.", "due_on" => due_on} =
             Enum.find(rows, &(&1["title"] =~ overdue.invoice_identifier))

    assert due_on == Date.to_iso8601(overdue.due_date)

    # The inbox writes these days without a year.
    assert %{"starts_on" => starts_on} = Enum.find(rows, &(&1["who"] == "Jan Kowalski"))
    assert starts_on == LocalDate.today() |> Date.add(10) |> Date.to_iso8601()
    refute Enum.any?(rows, &(&1["title"] =~ put_aside.invoice_identifier))
    assert brief["waiting_count"] == brief["waiting"] |> Enum.map(& &1["count"]) |> Enum.sum()

    # The team, the settings and the connections are the administrator's.
    assert [%{"count" => 1, "first" => [%{"title" => title}]}] = brief(accountant)["waiting"]
    assert title =~ overdue.invoice_identifier
  end

  test "costs that arrived long overdue share a row, and each still counts", %{
    tenant: tenant,
    accountant: accountant
  } do
    long_ago = Date.add(LocalDate.today(), -40)

    seed_cost_invoice(tenant, %{
      invoice_identifier: "FV/OLD/1",
      issue_date: long_ago,
      due_date: long_ago
    })

    seed_cost_invoice(tenant, %{invoice_identifier: "FV/5"})

    seed_cost_invoice(tenant, %{
      invoice_identifier: "FV/OLD/2",
      issue_date: long_ago,
      due_date: long_ago
    })

    brief = brief(accountant)

    assert %{"waiting_count" => 3, "waiting" => [%{"count" => 3, "first" => [old, fresh]}]} =
             brief

    refute old["title"] =~ "FV/"
    assert fresh["title"] =~ "FV/5"

    organization = Core.get_organization!(tenant, scope: accountant)

    assert CompanyQueue.count(accountant, organization, LocalDate.today()) ==
             brief["waiting_count"]
  end

  test "new records count from the given day, and no account number leaves", context do
    %{tenant: tenant, accountant: accountant} = context
    today = LocalDate.today()
    seed_cost_invoice(tenant, %{invoice_identifier: "FV/NEW"})

    seed_cost_invoice(tenant, %{
      invoice_identifier: "FV/OLD",
      inserted_at: DateTime.shift(DateTime.utc_now(), day: -10)
    })

    seed_transaction(tenant, %{})
    seed_transaction(tenant, %{inserted_at: DateTime.shift(DateTime.utc_now(), day: -10)})

    brief = brief(accountant)
    assert brief["since"] == today |> Date.add(-1) |> Date.to_iso8601()
    assert %{"count" => 1, "latest" => [%{"number" => "FV/NEW"}]} = brief["new_cost_invoices"]

    assert %{"count" => 1, "matched" => 0, "latest" => [%{"counterparty" => "Drukarnia Wzór"}]} =
             brief["new_transactions"]

    earlier = brief(accountant, %{"since" => today |> Date.add(-20) |> Date.to_iso8601()})
    assert earlier["new_cost_invoices"]["count"] == 2
    assert earlier["new_transactions"]["count"] == 2

    refute Jason.encode!(earlier) =~ String.slice(@account, 4, 20)
  end

  test "the accountant learns when the bank and KSeF were last fetched, and that an account stopped",
       context do
    %{tenant: tenant, accountant: accountant} = context

    fetched =
      bank_account_fixture_for_organization!(tenant, %{
        name: "Główne",
        gocardless_id: Ash.UUID.generate()
      })

    stopped =
      bank_account_fixture_for_organization!(tenant, %{
        name: "Zapasowe",
        gocardless_id: Ash.UUID.generate()
      })

    bank_account_fixture_for_organization!(tenant, %{name: "Dodane ręcznie"})

    seed_sync(fetched, :sync_from_gocardless, ~U[2026-03-10 08:05:00.000000Z])
    seed_sync(stopped, :sync_from_gocardless, ~U[2026-03-01 22:30:00.000000Z])
    seed_sync(stopped, :mark_sync_failed, ~U[2026-03-03 08:05:00.000000Z])

    brief = brief(accountant)

    assert Enum.sort_by(brief["bank_accounts"], & &1["name"]) == [
             %{
               "name" => "Główne",
               "currency" => "PLN",
               "last_fetched_at" => "2026-03-10 09:05",
               "stopped" => false
             },
             %{
               "name" => "Zapasowe",
               "currency" => "PLN",
               "last_fetched_at" => "2026-03-01 23:30",
               "stopped" => true
             }
           ]

    assert brief["ksef"] == %{"status" => "disconnected", "last_fetched_at" => nil}
  end

  test "lower roles, company API keys and other companies get nothing of it", context do
    %{tenant: tenant} = context
    seed_cost_invoice(tenant, %{})

    for role <- [:employee, :sales_invoicing, :invoicing] do
      scope = tenant |> user_in_org_fixture(%{role: role}) |> Scope.new!(tenant)
      refute tool(scope), "#{role} sees the brief"
    end

    refute :get_company_brief in AiTools.company_api()

    other = admin_fixture(%{plan: :przedsiebiorca})
    other_brief = other |> Scope.new!(other.member.organization_id) |> brief()
    assert other_brief["new_cost_invoices"] == %{"count" => 0, "latest" => []}
    refute Jason.encode!(other_brief) =~ "Acme"
  end

  test "a correction that lowers a cost does not read as another cost", %{
    tenant: tenant,
    accountant: accountant
  } do
    seed_cost_invoice(tenant, %{invoice_identifier: "FV/1", amount: Money.new!(:PLN, "-123.00")})

    seed_cost_invoice(tenant, %{
      invoice_identifier: "FV/1/K",
      invoice_type: :kor,
      amount: Money.new!(:PLN, "23.00")
    })

    latest = brief(accountant)["new_cost_invoices"]["latest"]

    assert latest |> Enum.map(&{&1["number"], &1["amount"]}) |> Enum.sort() ==
             [{"FV/1", "-123,00\u00A0zł"}, {"FV/1/K", "23,00\u00A0zł"}]
  end

  # Runs the tool as the assistant and MCP do.
  defp brief(scope, input \\ %{}) do
    {:ok, result, _raw} =
      AshAi.Tools.execute(tool(scope), %{"input" => input}, %{
        actor: scope.actor,
        tenant: scope.tenant
      })

    Jason.decode!(result)
  end

  defp tool(scope), do: Enum.find(ToolPolicy.tools(scope), &(&1.name == :get_company_brief))

  defp seed_cost_invoice(tenant, attributes) do
    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(
        %{
          organization_id: tenant,
          invoice_identifier: "FV/1",
          issue_date: Date.add(LocalDate.today(), -20),
          due_date: Date.add(LocalDate.today(), -5),
          payment_method: :bank_transfer,
          seller_display_name: "Acme Sp. z o.o.",
          account_number: @account,
          amount: Money.new!(:PLN, -100)
        },
        attributes
      )
    )
  end

  defp seed_transaction(tenant, attributes) do
    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          bank_account_id: bank_account_fixture_for_organization!(tenant).id,
          organization_id: tenant,
          amount: Money.new!(:PLN, -250),
          creditor_name: "Drukarnia Wzór",
          creditor_account: @account,
          booking_date: LocalDate.today(),
          value_date: LocalDate.today()
        },
        attributes
      )
    )
  end

  defp seed_sync(account, action, at) do
    Ash.Seed.seed!(Event, %{
      organization_id: account.organization_id,
      record_id: account.id,
      resource: BankAccount,
      action: action,
      action_type: :update,
      occurred_at: at
    })
  end

  defp seed_leave(tenant) do
    member = Ash.Seed.seed!(Member, %{organization_id: tenant, name: "Jan Kowalski"})

    Ash.Seed.seed!(LeaveRequest, %{
      organization_id: tenant,
      member_id: member.id,
      starts_on: Date.add(LocalDate.today(), 10),
      ends_on: Date.add(LocalDate.today(), 12),
      category: :leave,
      reason: :vacation,
      status: :pending
    })
  end
end
