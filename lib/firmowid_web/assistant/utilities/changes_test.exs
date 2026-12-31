defmodule FirmowidWeb.Assistant.Utilities.ChangesTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures, only: [seed_sales_invoice!: 2]

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidWeb.Assistant.Utilities.Changes
  alias FirmowidWeb.Assistant.Utilities.PaymentSteps

  setup do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    invoice =
      seed_sales_invoice!(
        %{
          invoice_number: "FV/1/2027",
          issue_date: LocalDate.today(),
          sale_date: LocalDate.today(),
          due_date: LocalDate.today(),
          currency: "PLN",
          invoice_type: :poland,
          ksef_invoice_kind: :vat,
          payment_method: :transfer,
          buyer_full_name: "Acme Sp. z o.o.",
          locked_at: DateTime.utc_now(:second),
          sales_invoice_items: [
            %{
              name: "Usługa",
              quantity: Decimal.new(1),
              unit: "szt.",
              unit_price: Decimal.new(1000),
              vat_rate: "23"
            }
          ]
        },
        scope: scope
      )

    %{scope: scope, account: bank_account_fixture!(admin), invoice: invoice}
  end

  describe "the card of linking transfers to a sales invoice" do
    test "shows the part of a transfer linked already before and after, as it is written",
         context do
      transfer = transfer!(pln("1230.00"), context)
      connect!(transfer, %{amount: pln("500.00")}, context)

      assert card([transfer.id], "700.00", context) ==
               [{text("500.00"), text("700.00")}, {text("730.00"), text("530.00")}]

      assert card([transfer.id], nil, context) == [{text("500.00"), text("1230.00")}]

      connect!(transfer, %{}, context)
      assert card([transfer.id], nil, context) == []
    end

    test "shows the part that grows beside a transfer that settles the invoice whole", context do
      linked = transfer!(pln("900.00"), context)
      connect!(linked, %{amount: pln("500.00")}, context)
      euro = transfer!(Money.new!(:EUR, "100.00"), context)

      assert card([linked.id, euro.id], nil, context) == [{text("500.00"), text("900.00")}]
    end

    test "refuses one amount for several transfers, as the write does", context do
      ids = for _transfer <- 1..2, do: transfer!(pln("1000.00"), context).id
      assert {:refused, _references, _reason} = preview(ids, "700.00", context)
    end

    test "is not there when a transfer is not found", context do
      assert preview([Ash.UUID.generate()], nil, context) == :error

      assert preview([transfer!(pln("10.00"), context).id, Ash.UUID.generate()], nil, context) ==
               :error
    end
  end

  test "a step that is not replayed is refused when it shares a record with one before it",
       context do
    %{scope: scope} = context
    member = scope.actor.member
    [first, second] = for _transfer <- 1..2, do: transfer!(pln("-100.00"), context).id
    cost = Ash.UUIDv7.generate()

    Ash.Seed.seed!(CostInvoice, %{
      id: cost,
      organization_id: scope.tenant,
      invoice_identifier: "FV/1/2027",
      issue_date: LocalDate.today(),
      seller_display_name: "Acme Sp. z o.o.",
      amount: pln("-100.00")
    })

    pay =
      &{"connect_transaction_salary", %{"id" => &1, "input" => Map.put(&2, "salary_month", &3)}}

    by_member = %{"salary_member_id" => member.id}

    connect_cost =
      {"connect_cost_invoice_transactions", %{"id" => cost, "input" => %{"transaction_ids" => [first]}}}

    for {calls, refused?} <- [
          # The same person, named by the membership and by the account.
          {[
             pay.(first, by_member, "2026-11-01"),
             pay.(second, %{"salary_user_id" => scope.actor.id}, "2026-11-01")
           ], true},
          {[pay.(first, by_member, "2026-10-01"), pay.(second, by_member, "2026-11-01")], false},
          # The inbox names a cost by the end of its id.
          {[
             connect_cost,
             {"skip_overdue_costs", %{"input" => %{"refs" => [String.slice(cost, -8, 8)]}}}
           ], true},
          {[connect_cost, {"a_tool_added_later", %{"input" => %{"ids" => [first]}}}], true},
          {[connect_cost, {"a_tool_added_later", %{"input" => %{"ids" => [second]}}}], false}
        ] do
      calls = for {name, arguments} <- calls, do: %{name: name, arguments: arguments}
      assert [{:ok, _done}, step] = calls |> PaymentSteps.follow(scope) |> Enum.map(& &1.step)
      assert match?({:error, _reason}, step) == refused?
    end
  end

  defp card(ids, amount, context) do
    assert {:ok, _references, changes} = preview(ids, amount, context)
    Enum.map(changes, &{&1.from, &1.to})
  end

  defp preview(ids, amount, %{invoice: invoice, scope: scope}) do
    amount = if amount, do: %{"amount" => %{"amount" => amount, "currency" => "PLN"}}, else: %{}

    call = %{
      name: "connect_sales_invoice_transactions",
      arguments: %{"id" => invoice.id, "input" => Map.put(amount, "transaction_ids", ids)}
    }

    [call] = PaymentSteps.follow([call], scope)
    Changes.preview(call, scope)
  end

  defp connect!(transfer, input, %{invoice: invoice, scope: scope}),
    do: Invoicing.connect_sales_invoice_transactions!(invoice, [transfer.id], input, scope: scope)

  defp transfer!(amount, %{scope: scope, account: account}) do
    Ash.Seed.seed!(Transaction, %{
      bank_account_id: account.id,
      organization_id: scope.tenant,
      amount: amount,
      booking_date: LocalDate.today(),
      value_date: LocalDate.today()
    })
  end

  defp text(amount), do: amount |> pln() |> Money.to_string!()
  defp pln(amount), do: Money.new!(:PLN, amount)
end
