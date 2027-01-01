defmodule Firmowid.Invoicing.MissingInvoicesTest do
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.Core
  alias Firmowid.Core.Member
  alias Firmowid.Finances.Transaction
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  # Old enough for every payment to be of a closed month and not to wait for KSeF.
  @months_ago 3

  setup do
    admin = admin_fixture()
    tenant = admin.member.organization_id
    accountant = user_fixture(%{role: :accountant, organization_id: tenant})

    %{
      tenant: tenant,
      admin: Scope.new!(admin, tenant),
      accountant: Scope.new!(accountant, tenant),
      account: bank_account_fixture_for_organization!(tenant),
      day: LocalDate.today() |> Date.beginning_of_month() |> Date.shift(month: -@months_ago)
    }
  end

  test "sums up by payee and currency, the largest first, what the inbox misses", context do
    %{accountant: accountant, account: account, day: day, tenant: tenant} = context
    payout_account = "PL27114020040000300201355387"

    Ash.Seed.seed!(Member, %{
      organization_id: tenant,
      name: "Jan Kowalski",
      bank_account_number: payout_account
    })

    transfer(account, day, "-100.00", %{creditor_name: "Drukarnia Wzór"})
    transfer(account, day, "-250.00", %{creditor_name: "Acme Sp. z o.o."})
    transfer(account, Date.add(day, 5), "-50.50", %{creditor_name: "ACME SP. Z O.O."})
    transfer(account, day, "-900.00", %{creditor_name: "Example Ltd", currency: :EUR})

    transfer(account, day, "-700.00", %{
      creditor_name: "Urząd Skarbowy",
      creditor_account: "PL05101000712221234567890000"
    })

    transfer(account, day, "-701.00", %{
      creditor_name: "Jan Kowalski",
      creditor_account: payout_account
    })

    transfer(account, day, "-702.00", %{creditor_name: "Kawiarnia Wzór", skip_invoicing: true})
    transfer(account, day, "703.00", %{debtor_name: "Klient Wzór"})
    put_aside = transfer(account, day, "-704.00", %{creditor_name: "Hotel Wzór"})
    Core.snooze_inbox_item!("missing-invoice-#{put_aside.id}", nil, scope: accountant)
    # The item all these transfers of earlier months are in the inbox hides none of them here.
    Core.snooze_inbox_item!("earlier-missing-invoices", 30, scope: accountant)

    transfer(account, day, "-18.00", %{remittance_information_unstructured: "Prowizja"})
    transfer(account, day, "-705.00", %{creditor_account: payout_account})

    result = missing(accountant)

    assert [
             {"ACME SP. Z O.O.", "300.50", 2},
             {"Drukarnia Wzór", "100.00", 1},
             {"Example Ltd", "900.00", 1}
           ] =
             Enum.map(result["payees"], &{&1["payee"], &1["amount"]["amount"], &1["count"]})

    assert result["count"] == 4
    assert [%{"count" => 3}, %{"count" => 1}] = result["totals"]

    assert %{"count" => 1, "transfers" => [%{"title" => "Prowizja"}]} = result["without_payee"]
  end

  test "a month has only its own payments", %{admin: admin, account: account, day: day} do
    transfer(account, day, "-100.00", %{creditor_name: "Drukarnia Wzór"})
    transfer(account, Date.add(day, -1), "-200.00", %{creditor_name: "Acme Sp. z o.o."})
    transfer(account, Date.add(day, -1), "-18.00", %{})

    assert %{"payees" => [%{"payee" => "Drukarnia Wzór"}], "without_payee" => %{"count" => 0}} =
             missing(admin, %{"month" => day |> Date.add(10) |> Date.to_iso8601()})

    assert %{"count" => 2, "without_payee" => %{"count" => 1}} = missing(admin)
  end

  test "lower roles do not get it, and another company sees nothing of this one", context do
    %{tenant: tenant, account: account, day: day} = context
    transfer(account, day, "-100.00", %{creditor_name: "Drukarnia Wzór"})

    for role <- [:invoicing, :sales_invoicing, :employee] do
      user = user_fixture(%{role: role, organization_id: tenant})
      refute tool(Scope.new!(user, tenant))
    end

    other = admin_fixture()

    assert %{"count" => 0, "payees" => [], "totals" => []} =
             missing(Scope.new!(other, other.member.organization_id))
  end

  # Runs the tool as the assistant and MCP do.
  defp missing(scope, input \\ %{}) do
    {:ok, result, _raw} =
      AshAi.Tools.execute(tool(scope), %{"input" => input}, %{
        actor: scope.actor,
        tenant: scope.tenant,
        context: %{}
      })

    Jason.decode!(result)
  end

  defp tool(scope), do: Enum.find(ToolPolicy.tools(scope), &(&1.name == :list_missing_invoices))

  defp transfer(account, day, amount, attributes) do
    {currency, attributes} = Map.pop(attributes, :currency, :PLN)

    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          bank_account_id: account.id,
          organization_id: account.organization_id,
          amount: Money.new!(currency, amount),
          booking_date: day,
          value_date: day
        },
        attributes
      )
    )
  end
end
