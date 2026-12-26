defmodule FirmowidMcp.BankDataTest do
  @moduledoc """
  An answer about payments says when Firmowid has not fetched the recent transfers, so an AI client
  does not call a paid invoice unpaid.
  """

  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures, only: [bank_account_fixture_for_organization!: 2]

  alias Firmowid.Events.Event
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.Requisition
  alias FirmowidMcp.Router

  @tools ~w(list_transactions list_cost_invoices list_payables calculate_late_payment_interest
            list_tax_payments)a

  setup do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    organization_id = owner.member.organization_id

    # Not an administrator: the sync events themselves are hidden from this role.
    %{
      owner: owner,
      organization_id: organization_id,
      accountant: user_in_org_fixture(organization_id, %{role: :accountant})
    }
  end

  test "says that no bank is connected, next to transfers and unpaid invoices only", %{
    accountant: accountant
  } do
    assert notice(accountant, "list_transactions") =~ "No bank is connected"

    assert notice(accountant, "list_cost_invoices", %{"overdue_on" => "2026-01-31"}) =~
             "/ustawienia/konta-bankowe"

    assert notice(accountant, "list_cost_invoices", %{"reconciliation" => "pending"})
    refute notice(accountant, "list_cost_invoices")
  end

  test "says since when transfers are missing, and nothing when they are fetched", %{
    accountant: accountant,
    organization_id: organization_id
  } do
    requisition =
      Ash.Seed.seed!(Requisition, %{
        id: Ash.UUID.generate(),
        organization_id: organization_id,
        status: :accepted
      })

    account =
      bank_account_fixture_for_organization!(organization_id, %{
        name: "Bank Testowy",
        gocardless_id: "account",
        requisition_id: requisition.id
      })

    synced!(account, ~U[2026-01-10 12:00:00.000000Z])

    assert notice(accountant, "list_transactions") =~
             "(Bank Testowy PLN: last fetched on 2026-01-10)"

    synced!(account, DateTime.utc_now())
    refute notice(accountant, "list_transactions")

    Ash.Seed.update!(requisition, %{status: :expired})
    assert notice(accountant, "list_transactions") =~ "Bank Testowy PLN: disconnected"

    Ash.Seed.update!(account, %{suspended_by_plan_at: DateTime.utc_now()})

    assert notice(accountant, "list_transactions") =~
             "Bank Testowy PLN: paused by the billing plan"
  end

  test "a gap in a foreign currency only does not put invoices in PLN in doubt", %{
    accountant: accountant,
    organization_id: organization_id
  } do
    [pln, eur] =
      for currency <- ["PLN", "EUR"] do
        bank_account_fixture_for_organization!(organization_id, %{
          name: "Bank Testowy",
          currency: currency,
          gocardless_id: currency
        })
      end

    synced!(pln, DateTime.utc_now())
    synced!(eur, ~U[2026-01-10 12:00:00.000000Z])

    text = notice(accountant, "list_transactions")
    assert text =~ "Recent transfers in EUR are missing"
    assert text =~ "Connected PLN accounts are up to date"
    refute text =~ "may already be paid"
  end

  test "answers about interest and what to pay say it too, and one about taxes tells the gap by itself",
       %{
         owner: owner,
         accountant: accountant,
         organization_id: organization_id
       } do
    account =
      bank_account_fixture_for_organization!(organization_id, %{
        name: "Bank Testowy",
        gocardless_id: "account"
      })

    notices = fn ->
      [
        notice(accountant, "list_payables"),
        notice(accountant, "calculate_late_payment_interest", %{
          "invoice_ids" => [Ash.UUIDv7.generate()]
        })
      ]
    end

    synced!(account, ~U[2026-01-10 12:00:00.000000Z])

    for notice <- notices.(),
        do: assert(notice =~ "(Bank Testowy PLN: last fetched on 2026-01-10)")

    refute notice(owner, "list_tax_payments")

    synced!(account, DateTime.utc_now())
    assert notices.() == [nil, nil]
  end

  defp synced!(account, occurred_at) do
    Ash.Seed.seed!(Event, %{
      organization_id: account.organization_id,
      record_id: account.id,
      resource: BankAccount,
      action: :sync_from_gocardless,
      action_type: :update,
      occurred_at: occurred_at,
      metadata: %{},
      data: %{},
      changed_attributes: %{},
      version: 1
    })
  end

  # The sentence after the data itself, or nil.
  defp notice(user, tool, input \\ %{}) do
    conn =
      :post
      |> Plug.Test.conn("/", %{
        "jsonrpc" => "2.0",
        "id" => "bank-data",
        "method" => "tools/call",
        "params" => %{"name" => tool, "arguments" => %{"input" => input}}
      })
      |> put_req_header("mcp-protocol-version", "2025-03-26")
      |> Ash.PlugHelpers.set_actor(user)
      |> Ash.PlugHelpers.set_tenant(user.member.organization_id)
      |> Router.call(Router.init(tools: @tools, mcp_resources: []))

    assert %{"result" => %{"isError" => false, "content" => [_data | notice]} = result} =
             Jason.decode!(conn.resp_body)

    text = List.first(notice)["text"]
    # Some clients show the model only the structured content.
    assert result["structuredContent"]["bank_data_notice"] == text
    text
  end
end
