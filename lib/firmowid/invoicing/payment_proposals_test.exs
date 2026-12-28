defmodule Firmowid.Invoicing.PaymentProposalsTest do
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias AshAi.Tools
  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.Core
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  setup do
    admin = admin_fixture()
    tenant = admin.member.organization_id
    accountant = user_fixture(%{role: :accountant, organization_id: tenant})

    %{
      tenant: tenant,
      admin: Scope.new!(admin, tenant),
      accountant: Scope.new!(accountant, tenant)
    }
  end

  test "lists the inbox's pairs with what agrees, without those put aside or of another month",
       context do
    %{tenant: tenant, admin: admin, accountant: accountant} = context
    account = bank_account_fixture_for_organization!(tenant)
    day = Date.add(LocalDate.today(), -40)

    {invoice, transfer} = pair(account, day, "FV/7/2026", "-1230.00")
    {aside, aside_transfer} = pair(account, day, "FV/8/2026", "-615.00")
    Core.snooze_inbox_item!("overdue-cost-#{aside.id}-#{aside_transfer.id}", 7, scope: admin)

    assert %{"has_bank_account" => true, "count" => 1, "proposals" => [proposal]} =
             proposals(accountant)

    assert %{
             "side" => "cost",
             "refund" => false,
             "agrees" => ["number", "party", "total"],
             "invoice_number" => "FV/7/2026",
             "transfer_title" => "FV/7/2026"
           } = proposal

    assert {proposal["invoice_id"], proposal["transaction_id"]} == {invoice.id, transfer.id}

    month = fn day -> proposals(accountant, %{"month" => Date.to_iso8601(day)})["count"] end
    assert month.(day) == 1
    assert month.(Date.shift(day, month: -1)) == 0
  end

  test "tells a seller's refund from a payment", %{tenant: tenant, accountant: accountant} do
    account = bank_account_fixture_for_organization!(tenant)
    day = Date.add(LocalDate.today(), -40)
    correction = %{invoice_type: :kor, original_invoice_ksef_number: "KSEF-ELSEWHERE"}
    {invoice, transfer} = pair(account, day, "KOR/3/2026", "200.00", correction)

    Ash.Seed.update!(transfer, %{
      debtor_name: "Drukarnia Wzór",
      creditor_name: "Firmowid Sp. z o.o."
    })

    assert %{"proposals" => [%{"side" => "cost", "refund" => true} = proposal]} =
             proposals(accountant)

    assert {proposal["invoice_id"], proposal["transaction_id"]} == {invoice.id, transfer.id}
  end

  test "says that there is no bank, gives lower roles nothing and another company no pair",
       context do
    %{tenant: tenant, admin: admin} = context
    assert %{"has_bank_account" => false, "count" => 0, "proposals" => []} = proposals(admin)

    tenant
    |> bank_account_fixture_for_organization!()
    |> pair(Date.add(LocalDate.today(), -40), "FV/7/2026", "-1230.00")

    for role <- [:invoicing, :sales_invoicing, :employee] do
      user = user_fixture(%{role: role, organization_id: tenant})
      refute tool(Scope.new!(user, tenant))
    end

    other = admin_fixture()
    assert %{"count" => 0} = proposals(Scope.new!(other, other.member.organization_id))
  end

  # Runs the tool as the assistant and MCP do.
  defp proposals(scope, input \\ %{}) do
    {:ok, result, _raw} =
      Tools.execute(tool(scope), %{"input" => input}, %{
        actor: scope.actor,
        tenant: scope.tenant,
        context: %{}
      })

    Jason.decode!(result)
  end

  defp tool(scope), do: Enum.find(ToolPolicy.tools(scope), &(&1.name == :list_payment_proposals))

  defp pair(account, day, number, amount, attrs \\ %{}) do
    invoice =
      Ash.Seed.seed!(
        CostInvoice,
        Map.merge(
          %{
            organization_id: account.organization_id,
            invoice_identifier: number,
            issue_date: Date.add(day, -7),
            due_date: day,
            payment_method: :bank_transfer,
            seller: "Drukarnia Wzór",
            seller_display_name: "Drukarnia Wzór",
            amount: Money.new!(:PLN, amount)
          },
          attrs
        )
      )

    transfer =
      Ash.Seed.seed!(Transaction, %{
        organization_id: account.organization_id,
        bank_account_id: account.id,
        amount: Money.new!(:PLN, amount),
        creditor_name: "Drukarnia Wzór",
        remittance_information_unstructured: number,
        booking_date: day,
        value_date: day
      })

    {invoice, transfer}
  end
end
