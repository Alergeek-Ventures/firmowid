defmodule Firmowid.Analysis.AnalysisTest do
  @moduledoc "Regression coverage for how sales documents and bank entries count in the analysis."
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Analysis
  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Analysis.Entry
  alias Firmowid.Analysis.TagDefinition
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InboxCosts
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.SalesInvoiceSettlementEntry
  alias Firmowid.Scope

  test "a negative standalone correction reduces the result but is not a receivable" do
    user = admin_fixture()
    organization_id = user.member.organization_id
    scope = %Scope{actor: user, tenant: organization_id}

    seed_sales_invoice!(organization_id, "FV/1/2026", Decimal.new("100"))
    seed_sales_invoice!(organization_id, "KZ/1/2026", Decimal.new("-40"), :kor)

    summary = Analysis.get_organization_yearly_totals(2026, [], scope)
    march = Enum.find(summary.months, &(&1.month == ~D[2026-03-01]))

    assert Decimal.equal?(march.unpaid.income, Decimal.new("123.00"))
  end

  test "a negative standalone correction keeps its sign in the result" do
    user = admin_fixture()
    organization_id = user.member.organization_id
    scope = %Scope{actor: user, tenant: organization_id}

    seed_sales_invoice!(organization_id, "FV/1/2026", Decimal.new("100"), :vat, skip_invoicing: true)

    seed_sales_invoice!(organization_id, "KZ/1/2026", Decimal.new("-40"), :kor, skip_invoicing: true)

    summary = Analysis.get_organization_yearly_totals(2026, [], scope)
    march = Enum.find(summary.months, &(&1.month == ~D[2026-03-01]))

    assert Decimal.equal?(march.totals.net_profit, Decimal.new("73.80"))
  end

  test "a negative standalone correction lowers income, not expenses" do
    user = admin_fixture()
    organization_id = user.member.organization_id
    scope = %Scope{actor: user, tenant: organization_id}

    seed_sales_invoice!(organization_id, "FV/1/2026", Decimal.new("100"), :vat, skip_invoicing: true)

    seed_sales_invoice!(organization_id, "KZ/1/2026", Decimal.new("-40"), :kor, skip_invoicing: true)

    summary = Analysis.get_organization_yearly_totals(2026, [], scope)
    march = Enum.find(summary.months, &(&1.month == ~D[2026-03-01]))

    assert Decimal.equal?(march.totals.total_income, Decimal.new("73.80"))
    assert Decimal.equal?(march.totals.total_expenses, Decimal.new("0"))
  end

  test "the entry list splits a negative standalone correction with the sign of the totals" do
    user = admin_fixture()
    organization_id = user.member.organization_id
    scope = %Scope{actor: user, tenant: organization_id}
    project = TagDefinition.create_category!(%{name: "Sklep", overhead: false}, scope: scope)

    correction =
      seed_sales_invoice!(organization_id, "KZ/1/2026", Decimal.new("-40"), :kor, skip_invoicing: true)

    EntityTag.set_entity_project_tags!(
      %{
        entity_type: :sales_invoice,
        resource_id: correction.id,
        tag_definition_ids: [project.id]
      },
      scope: scope
    )

    # The dashboard filtered to the project lowers its income.
    summary =
      Analysis.get_organization_yearly_totals(
        2026,
        [tag_filters: [{:project, project.id}]],
        scope
      )

    march = Enum.find(summary.months, &(&1.month == ~D[2026-03-01]))
    assert Decimal.equal?(march.totals.total_income, Decimal.new("-49.20"))

    assert %{entries: [entry]} = Entry.list!(~D[2026-03-01], ~D[2026-03-31], scope: scope)
    assert Decimal.equal?(entry.amount_pln, Decimal.new("-49.20"))

    assert [%{kind: :project, name: "Sklep", amount_pln: allocated}] = entry.allocation
    assert Decimal.equal?(allocated, Decimal.new("-49.20"))
  end

  test "a negative VAT invoice counts as a positive amount, as before" do
    user = admin_fixture()
    organization_id = user.member.organization_id
    scope = %Scope{actor: user, tenant: organization_id}

    seed_sales_invoice!(organization_id, "FV/2/2026", Decimal.new("-40"), :vat, skip_invoicing: true)

    summary = Analysis.get_organization_yearly_totals(2026, [], scope)
    march = Enum.find(summary.months, &(&1.month == ~D[2026-03-01]))

    assert Decimal.equal?(march.totals.total_income, Decimal.new("49.20"))
  end

  test "an advance and the settlement invoice deducting it count once" do
    user = admin_fixture()
    organization_id = user.member.organization_id
    scope = %Scope{actor: user, tenant: organization_id}

    advance =
      seed_sales_invoice!(organization_id, "ZAL/1/2026", Decimal.new("100"), :advance, skip_invoicing: true)

    settlement =
      seed_sales_invoice!(organization_id, "ROZ/1/2026", Decimal.new("200"), :settlement, skip_invoicing: true)

    Ash.Seed.seed!(SalesInvoiceSettlementEntry, %{
      sales_invoice_id: settlement.id,
      advance_invoice_id: advance.id,
      organization_id: organization_id,
      index: 0,
      kind: :deduction,
      amount: Decimal.new("123.00"),
      reason: "Zaliczka nr ZAL/1/2026"
    })

    summary = Analysis.get_organization_yearly_totals(2026, [], scope)
    march = Enum.find(summary.months, &(&1.month == ~D[2026-03-01]))

    # The advance's 123.00 and the 123.00 left on the settlement, not its whole 246.00 gross.
    assert Decimal.equal?(march.totals.total_income, Decimal.new("246.00"))
  end

  # 100.00 less an earlier overpayment of 130.00: the 30.00 to refund is neither income nor the cost.
  test "an overpaid cost invoice counts as no income, and a transfer that prepaid it stays a cost" do
    user = admin_fixture()
    organization_id = user.member.organization_id
    scope = %Scope{actor: user, tenant: organization_id}

    [waiting, _skipped] =
      overpaid =
      for {number, skipped?} <- [{"KSEF-WAITING", false}, {"KSEF-SKIPPED", true}] do
        Ash.Seed.seed!(CostInvoice, %{
          due_date: ~D[2026-03-15],
          seller: "Acme Energia Sp. z o.o.",
          invoice_identifier: number,
          ksef_number: "#{number}-#{System.unique_integer([:positive])}",
          invoice_type: :vat,
          sale_date: ~D[2026-03-10],
          issue_date: ~D[2026-03-10],
          amount: Money.new!(:PLN, "30.00"),
          skip_invoicing: skipped?,
          organization_id: organization_id
        })
      end

    summary = Analysis.get_organization_yearly_totals(2026, [], scope)
    march = Enum.find(summary.months, &(&1.month == ~D[2026-03-01]))

    assert Decimal.equal?(march.unpaid.income, 0)
    assert Decimal.equal?(march.totals.total_income, 0)
    assert Decimal.equal?(march.totals.total_expenses, 0)

    # Skipped as history, it is past its due date but nothing to pay.
    assert InboxCosts.list(:skipped, scope) == []

    # Linked to the invoice, the prepayment would be in no figure.
    bank_account = bank_account_fixture!(user)

    [prepayment, payment] =
      for amount <- ["-130.00", "-20.00"] do
        Ash.Seed.seed!(Transaction, %{
          bank_account_id: bank_account.id,
          organization_id: organization_id,
          amount: Money.new!("PLN", amount),
          creditor_name: "Acme Energia Sp. z o.o.",
          booking_date: ~D[2026-03-02],
          value_date: ~D[2026-03-02]
        })
      end

    assert {:error, error} =
             Invoicing.connect_cost_invoice_transactions(waiting, [prepayment.id], scope: scope)

    assert Exception.message(error) =~ "The seller owes you a refund on this invoice"

    Finances.set_transaction_skip_invoicing!(prepayment, %{skip_invoicing: true}, scope: scope)
    summary = Analysis.get_organization_yearly_totals(2026, [], scope)
    march = Enum.find(summary.months, &(&1.month == ~D[2026-03-01]))
    assert Decimal.equal?(Decimal.abs(march.totals.total_expenses), 130)

    # A correction states a cost of its own, and once it exceeds the refund, a transfer pays the rest.
    for %{ksef_number: number, skip_invoicing: skipped?} <- overpaid do
      Ash.Seed.seed!(CostInvoice, %{
        seller: "Acme Energia Sp. z o.o.",
        invoice_identifier: "KOR",
        ksef_number: "KOR-#{number}",
        original_invoice_ksef_number: number,
        invoice_type: :kor,
        sale_date: ~D[2026-03-10],
        issue_date: ~D[2026-03-10],
        amount: Money.new!(:PLN, "-50.00"),
        skip_invoicing: skipped?,
        organization_id: organization_id
      })
    end

    summary = Analysis.get_organization_yearly_totals(2026, [], scope)
    march = Enum.find(summary.months, &(&1.month == ~D[2026-03-01]))

    assert Decimal.equal?(march.unpaid.income, 0)
    assert Decimal.equal?(Decimal.abs(march.unpaid.expenses), 50)
    assert Decimal.equal?(Decimal.abs(march.totals.total_expenses), 180)

    assert {:ok, _paid} =
             Invoicing.connect_cost_invoice_transactions(waiting, [payment.id], scope: scope)
  end

  test "an invoice paid in part counts what came as income and only the rest as unpaid" do
    user = admin_fixture()
    organization_id = user.member.organization_id
    scope = %Scope{actor: user, tenant: organization_id}
    bank_account = bank_account_fixture!(user)
    invoice = seed_sales_invoice!(organization_id, "FV/1/2026", Decimal.new("1000"))

    [part, rest, draft_part] =
      for amount <- ["1000.00", "230.00", "1000.00"] do
        Ash.Seed.seed!(Transaction, %{
          bank_account_id: bank_account.id,
          organization_id: organization_id,
          amount: Money.new!("PLN", amount),
          debtor_name: "Acme Sp. z o.o.",
          booking_date: ~D[2026-03-10],
          value_date: ~D[2026-03-10]
        })
      end

    # Income in PLN and in the original currency, what is unpaid, and the amount of the one entry.
    counted = fn month ->
      summary = Analysis.get_organization_yearly_totals(2026, [], scope)
      figures = Enum.find(summary.months, &(&1.month == month))
      %{entries: entries} = Entry.list!(month, month, scope: scope)

      Enum.map(
        [
          figures.totals.total_income,
          figures.totals_by_currency["PLN"].total_income,
          figures.unpaid.income | Enum.map(entries, & &1.amount)
        ],
        &(&1 |> Decimal.round(2) |> Decimal.to_string())
      )
    end

    Invoicing.connect_sales_invoice_transactions!(invoice, [part.id], scope: scope)
    assert counted.(~D[2026-03-01]) == ["1000.00", "1000.00", "230.00", "1000.00"]

    # Skipping the rest says that it was settled elsewhere.
    skipped = Invoicing.skip_sales_invoice!(invoice, scope: scope)
    assert counted.(~D[2026-03-01]) == ["1230.00", "1230.00", "0.00", "1230.00"]

    skipped
    |> Invoicing.restore_sales_invoice!(scope: scope)
    |> Invoicing.connect_sales_invoice_transactions!([rest.id], scope: scope)

    assert counted.(~D[2026-03-01]) == ["1230.00", "1230.00", "0.00", "1230.00"]

    # A draft is never listed as unpaid, so it counts whole.
    draft =
      seed_sales_invoice!(organization_id, nil, Decimal.new("1000"), :vat, sale_date: ~D[2026-04-02])

    Invoicing.connect_sales_invoice_transactions!(draft, [draft_part.id], scope: scope)
    assert counted.(~D[2026-04-01]) == ["1230.00", "1230.00", "0.00", "1230.00"]
  end

  test "a cost paid in part counts what was paid and only the rest as unpaid" do
    user = admin_fixture()
    organization_id = user.member.organization_id
    scope = %Scope{actor: user, tenant: organization_id}
    bank_account = bank_account_fixture!(user)

    invoice =
      Ash.Seed.seed!(CostInvoice, %{
        seller: "Acme Sp. z o.o.",
        invoice_identifier: "FV/1/2026",
        sale_date: ~D[2026-03-10],
        issue_date: ~D[2026-03-10],
        amount: Money.new!(:PLN, "-1230.00"),
        organization_id: organization_id
      })

    [part, rest] =
      for amount <- ["-1000.00", "-230.00"] do
        Ash.Seed.seed!(Transaction, %{
          bank_account_id: bank_account.id,
          organization_id: organization_id,
          amount: Money.new!("PLN", amount),
          creditor_name: "Acme Sp. z o.o.",
          booking_date: ~D[2026-03-10],
          value_date: ~D[2026-03-10]
        })
      end

    # The month's cost, what is unpaid, and the amount of the one entry.
    counted = fn day ->
      summary = Analysis.get_organization_yearly_totals(2026, [], scope)
      month = Enum.find(summary.months, &(&1.month == day))
      %{entries: entries} = Entry.list!(day, day, scope: scope)

      Enum.map(
        [
          month.totals.total_expenses,
          month.unpaid.expenses | Enum.map(entries, & &1.amount)
        ],
        &(&1 |> Decimal.abs() |> Decimal.round(2) |> Decimal.to_string())
      )
    end

    Invoicing.connect_cost_invoice_transactions!(invoice, [part.id], scope: scope)
    assert counted.(~D[2026-03-01]) == ["1000.00", "230.00", "1000.00"]

    # Skipping the rest says that it was settled elsewhere.
    skipped = Invoicing.skip_cost_invoice!(invoice, scope: scope)
    assert counted.(~D[2026-03-01]) == ["1230.00", "0.00", "1230.00"]

    skipped
    |> Invoicing.restore_cost_invoice!(scope: scope)
    |> Invoicing.connect_cost_invoice_transactions!([rest.id], scope: scope)

    assert counted.(~D[2026-03-01]) == ["1230.00", "0.00", "1230.00"]

    # What the seller says was paid before the issue is paid, also without a transfer.
    for {day, before, expected} <- [
          {~D[2026-04-01], "400.00", ["400.00", "600.00", "400.00"]},
          {~D[2026-05-01], "1000.00", ["1000.00", "0.00", "1000.00"]},
          {~D[2026-06-01], "0.00", ["0.00", "1000.00"]}
        ] do
      Ash.Seed.seed!(CostInvoice, %{
        seller: "Acme Sp. z o.o.",
        invoice_identifier: "FV/2/2026",
        sale_date: day,
        issue_date: day,
        amount: Money.new!(:PLN, "-1000.00"),
        paid_before_issue: Decimal.new(before),
        organization_id: organization_id
      })

      assert counted.(day) == expected
    end
  end

  test "a settlement invoice whose advance exceeds it lowers income by the refund" do
    user = admin_fixture()
    organization_id = user.member.organization_id
    scope = %Scope{actor: user, tenant: organization_id}

    advance =
      seed_sales_invoice!(organization_id, "ZAL/1/2026", Decimal.new("300"), :advance, skip_invoicing: true)

    settlement =
      seed_sales_invoice!(organization_id, "ROZ/1/2026", Decimal.new("200"), :settlement, skip_invoicing: true)

    Ash.Seed.seed!(SalesInvoiceSettlementEntry, %{
      sales_invoice_id: settlement.id,
      advance_invoice_id: advance.id,
      organization_id: organization_id,
      index: 0,
      kind: :deduction,
      amount: Decimal.new("369.00"),
      reason: "Zaliczka nr ZAL/1/2026"
    })

    summary = Analysis.get_organization_yearly_totals(2026, [], scope)
    march = Enum.find(summary.months, &(&1.month == ~D[2026-03-01]))

    # The advance's 369.00 less the 123.00 owed back is the order's 246.00 gross.
    assert Decimal.equal?(march.totals.total_income, Decimal.new("246.00"))
    assert Decimal.equal?(march.totals.total_expenses, Decimal.new("0"))
  end

  test "a currency exchange between own accounts is neither income nor a cost, unlike the bank's fee" do
    user = admin_fixture()
    organization_id = user.member.organization_id
    scope = %Scope{actor: user, tenant: organization_id}
    bank_account = bank_account_fixture!(user)

    seed = fn code, amount ->
      Ash.Seed.seed!(Transaction, %{
        bank_account_id: bank_account.id,
        organization_id: organization_id,
        revolut_transaction_code: code,
        amount: Money.new!("PLN", amount),
        creditor_name: if(String.starts_with?(amount, "-"), do: "Revolut", else: "Acme"),
        debtor_name: if(String.starts_with?(amount, "-"), do: "Acme", else: "Revolut"),
        booking_date: ~D[2026-03-02],
        value_date: ~D[2026-03-02],
        skip_invoicing: true
      })
    end

    seed.("EXCHANGE", "-430.00")
    seed.("EXCHANGE", "425.00")
    seed.("CHARGE", "-50.00")

    summary = Analysis.get_organization_yearly_totals(2026, [], scope)
    march = Enum.find(summary.months, &(&1.month == ~D[2026-03-01]))

    assert Decimal.equal?(march.totals.total_income, Decimal.new("0"))
    assert Decimal.equal?(march.totals.total_expenses, Decimal.new("-50.00"))
  end

  test "each month of the year summary equals that month's own totals" do
    user = admin_fixture()
    organization_id = user.member.organization_id
    scope = %Scope{actor: user, tenant: organization_id}
    bank_account = bank_account_fixture!(user)

    for {number, sale_date} <- [
          {"FV/1/2026", ~D[2026-01-31]},
          {"FV/2/2026", ~D[2026-02-01]},
          {"FV/3/2026", ~D[2026-12-31]}
        ] do
      seed_sales_invoice!(organization_id, number, Decimal.new("100"), :vat,
        sale_date: sale_date,
        skip_invoicing: true
      )
    end

    # Its correction moves the sale from January to March.
    moved =
      seed_sales_invoice!(organization_id, "FV/4/2026", Decimal.new("700"), :vat,
        sale_date: ~D[2026-01-15],
        skip_invoicing: true
      )

    seed_sales_invoice!(organization_id, "KOR/4/2026", Decimal.new("650"), :kor,
      sale_date: ~D[2026-03-01],
      corrected_invoice_id: moved.id,
      corrected_invoice_number: nil,
      corrected_invoice_date: nil
    )

    Ash.Seed.seed!(CostInvoice, %{
      seller: "Acme Energia Sp. z o.o.",
      invoice_identifier: "K/1",
      invoice_type: :vat,
      sale_date: ~D[2026-02-28],
      issue_date: ~D[2026-03-05],
      amount: Money.new!(:EUR, "-30.00"),
      skip_invoicing: true,
      organization_id: organization_id
    })

    # A transfer counts in the month it was booked in, one that pays a salary in the salary's month.
    for {amount, booking_date, attrs} <- [
          {"-11.00", ~D[2026-01-31], %{skip_invoicing: true}},
          {"-13.00", ~D[2026-02-01], %{skip_invoicing: true}},
          {"-17.00", ~D[2026-02-10], %{salary_user_id: user.id, salary_month: ~D[2026-01-01]}},
          {"-19.00", ~D[2027-01-10], %{salary_user_id: user.id, salary_month: ~D[2026-12-01]}}
        ] do
      Ash.Seed.seed!(
        Transaction,
        Map.merge(attrs, %{
          bank_account_id: bank_account.id,
          organization_id: organization_id,
          amount: Money.new!("PLN", amount),
          creditor_name: "Acme",
          booking_date: booking_date,
          value_date: booking_date
        })
      )
    end

    # The number of months with costs: the invoices and the transfers above, then the salaries alone.
    for {filters, months} <- [{[], 3}, {[{:company}], 2}] do
      summary = Analysis.get_organization_yearly_totals(2026, [tag_filters: filters], scope)

      for %{month: month, totals: totals} <- summary.months do
        own =
          Analysis.get_organization_totals(
            month,
            Date.end_of_month(month),
            [tag_filters: filters],
            scope
          )

        assert totals == Map.take(own, Map.keys(totals))
      end

      assert Enum.count(summary.months, &Decimal.negative?(&1.totals.total_expenses)) == months
    end
  end

  defp seed_sales_invoice!(organization_id, invoice_number, unit_price, kind \\ :vat, opts \\ []) do
    attrs = %{
      invoice_number: invoice_number,
      sale_date: ~D[2026-03-02],
      issue_date: ~D[2026-03-02],
      due_date: ~D[2026-03-16],
      payment_method: :transfer,
      currency: "PLN",
      buyer_type: :company,
      buyer_display_name: "Acme Sp. z o.o.",
      buyer_full_name: "Acme Sp. z o.o.",
      seller_display_name: "Synthetic Seller",
      organization_id: organization_id,
      ksef_invoice_kind: kind
    }

    attrs =
      if kind == :kor,
        do:
          Map.merge(attrs, %{
            corrected_invoice_number: "FV/POZA-KSEF/1",
            corrected_invoice_date: ~D[2026-02-01]
          }),
        else: attrs

    invoice = Ash.Seed.seed!(SalesInvoice, Map.merge(attrs, Map.new(opts)))

    Ash.Seed.seed!(SalesInvoiceItem, %{
      sales_invoice_id: invoice.id,
      name: "Usługa",
      index: 0,
      quantity: Decimal.new("1"),
      unit: "szt.",
      unit_price: unit_price,
      vat_rate: "23",
      organization_id: organization_id
    })

    invoice
  end
end
