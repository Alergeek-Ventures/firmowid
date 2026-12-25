defmodule Firmowid.Analysis.CashOutlookTest do
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  alias Firmowid.Analysis.CashOutlook
  alias Firmowid.Finances
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Scope

  @today ~D[2026-03-02]

  test "an expense due before a larger income still needs money today" do
    outlook =
      CashOutlook.build(
        [
          entry(~D[2026-03-20], "9000.00"),
          entry(~D[2026-03-10], "-1500.50"),
          # The same day: the expense counts first, so the income cannot hide it.
          entry(~D[2026-03-12], "4000.00"),
          entry(~D[2026-03-12], "-700.00"),
          entry(~D[2026-03-01], "-800.00"),
          entry(~D[2026-03-05], Money.new!(:EUR, "-300.00"))
        ],
        @today
      )

    assert outlook.needed == Money.new!(:PLN, "2200.50")
    assert outlook.low_on == ~D[2026-03-12]
    assert List.last(outlook.rows).balance == Money.new!(:PLN, "10799.50")
    assert [%{date: ~D[2026-03-01]}] = outlook.overdue
    assert [%{date: ~D[2026-03-05]}] = outlook.foreign

    # An income that comes first leaves nothing to put aside.
    covered =
      CashOutlook.build([entry(~D[2026-03-10], "-50.00"), entry(~D[2026-03-05], "80.00")], @today)

    assert %{low_on: nil, needed: needed} = covered
    assert Money.zero?(needed)
  end

  test "an invoice with an expected payment counts once, beside a tax forecast" do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    paid_on_issue = sales_invoice!(scope, "FV/1/2026")
    sales_invoice!(scope, "FV/2/2026")

    Finances.create_expected_transaction!(
      %{
        date: ~D[2026-03-16],
        amount: Money.new!(:PLN, "123.00"),
        description: "FV/1/2026",
        sales_invoice_ids: [paid_on_issue.id]
      },
      scope: scope
    )

    Finances.create_expected_transaction!(
      %{date: ~D[2026-03-31], amount: Money.new!(:PLN, "-500.00"), description: "VAT"},
      scope: scope,
      private_arguments: %{forecast_key: "vat:2026-02"}
    )

    # The first day after the 30, and an invoice paid on issue today: its money has already come.
    Finances.create_expected_transaction!(
      %{date: ~D[2026-04-01], amount: Money.new!(:PLN, "-70.00"), description: "Too late"},
      scope: scope
    )

    Finances.create_expected_transaction!(
      %{
        date: @today,
        amount: Money.new!(:PLN, "123.00"),
        description: "FV/3/2026",
        sales_invoice_ids: [sales_invoice!(scope, "FV/3/2026").id]
      },
      scope: scope
    )

    cost_invoice!(scope)

    entries =
      scope |> CashOutlook.entries(@today) |> Enum.map(&{&1.label, &1.amount}) |> Enum.sort()

    assert entries == [
             {"Acme Sp. z o.o. · FV/2/2026", Money.new!(:PLN, "123.00")},
             {"FV/1/2026", Money.new!(:PLN, "123.00")},
             {"Synthetic Hosting · H/7", Money.new!(:PLN, "-300.00")},
             {"VAT", Money.new!(:PLN, "-500.00")}
           ]
  end

  defp entry(date, %Money{} = amount), do: %{date: date, amount: amount, label: "Acme"}
  defp entry(date, amount), do: entry(date, Money.new!(:PLN, amount))

  defp cost_invoice!(scope) do
    Ash.Seed.seed!(CostInvoice, %{
      organization_id: scope.tenant,
      seller: "Synthetic Hosting",
      invoice_identifier: "H/7",
      amount: Money.new!(:PLN, "-300.00"),
      issue_date: ~D[2026-03-02],
      sale_date: ~D[2026-03-02],
      due_date: ~D[2026-03-31],
      payment_method: :bank_transfer
    })
  end

  defp sales_invoice!(scope, number) do
    InvoicingFixtures.seed_sales_invoice!(
      %{
        invoice_number: number,
        sale_date: ~D[2026-03-02],
        issue_date: ~D[2026-03-02],
        due_date: ~D[2026-03-16],
        payment_method: :transfer,
        currency: "PLN",
        buyer_type: :company,
        buyer_display_name: "Acme Sp. z o.o.",
        buyer_full_name: "Acme Sp. z o.o.",
        seller_display_name: "Synthetic Seller",
        ksef_invoice_kind: :vat,
        sales_invoice_items: [
          %{
            name: "Usługa",
            quantity: Decimal.new("1"),
            unit: "szt.",
            unit_price: Decimal.new("100")
          }
        ]
      },
      scope: scope
    )
  end
end
