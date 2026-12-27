defmodule Firmowid.Invoicing.RecurringInvoiceTest do
  @moduledoc "What a cycle does with its occurrences."
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  alias Ash.Error.Forbidden
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.RecurringInvoice.MonthInName
  alias Firmowid.Invoicing.RecurringInvoice.Occurrences
  alias Firmowid.Invoicing.RecurringInvoice.Schedule
  alias Firmowid.Invoicing.Workers.RecurringInvoicesWorker
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  setup do
    scope = company!(:mini)
    %{scope: scope, cycle: start!(scope)}
  end

  test "the schedule keeps to the month, however short, and to the end" do
    cycle = %{
      rhythm: :monthly,
      issue_day: 31,
      issue_date: ~D[2026-12-27],
      ends_on: ~D[2027-03-31]
    }

    dates = fn cycle ->
      cycle |> Schedule.periods(~D[2028-01-31]) |> Enum.map(&Schedule.date(cycle, &1))
    end

    assert dates.(cycle) == [~D[2026-12-27], ~D[2027-01-31], ~D[2027-02-28], ~D[2027-03-31]]
    assert dates.(%{cycle | rhythm: :quarterly}) == [~D[2026-12-27], ~D[2027-03-31]]
    assert dates.(%{cycle | rhythm: :yearly, ends_on: nil}) == [~D[2026-12-27], ~D[2027-12-31]]
  end

  test "the month in a name moves, also the one billed a month later" do
    assert "Opieka, Grudzień 2026"
           |> MonthInName.mark(~D[2026-12-27])
           |> MonthInName.fill(~D[2027-01-01]) ==
             "Opieka, styczeń 2027"

    assert "Opieka, listopad 2026"
           |> MonthInName.mark(~D[2026-12-01])
           |> MonthInName.fill(~D[2027-01-01]) ==
             "Opieka, grudzień 2026"
  end

  test "a change of the cycle leaves alone what a person edited, until it is restored", %{
    scope: scope,
    cycle: cycle
  } do
    [edited | others] = open(scope)
    assert others != []

    Invoicing.update_expected_invoice!(edited, %{sales_invoice_items: [line("Audit", "3000")]}, scope: scope)

    Invoicing.update_recurring_invoice!(cycle, %{sales_invoice_items: [line("Care", "2000")]}, scope: scope)

    assert [%{amount: kept, edited_at: %DateTime{}} = edited | changed] = open(scope)
    assert Money.equal?(kept, Money.new(:PLN, "3690.00"))
    assert Enum.all?(changed, &Money.equal?(&1.amount, Money.new(:PLN, "2460.00")))

    restored = Invoicing.follow_recurring_invoice!(edited, scope: scope)
    assert {restored.edited_at, Enum.map(restored.items, & &1.name)} == {nil, ["Care"]}
    assert Money.equal?(restored.amount, Money.new(:PLN, "2460.00"))
  end

  test "a pause hides the occurrences and nothing is issued for it afterwards", %{
    scope: scope,
    cycle: cycle
  } do
    [missed | _later] = planned = open(scope)
    cycle = Invoicing.pause_recurring_invoice!(cycle, scope: scope)
    assert open(scope) == []

    Ash.Seed.update!(missed, %{issue_date: Date.add(LocalDate.today(), -2)})
    Invoicing.resume_recurring_invoice!(cycle, scope: scope)
    assert Enum.map(open(scope), & &1.id) == planned |> tl() |> Enum.map(& &1.id)
  end

  test "the daily run adds each occurrence once, and none on the free plan", %{
    scope: scope,
    cycle: cycle
  } do
    [first | rest] = open(scope)
    Invoicing.remove_invoice_occurrence!(first, scope: scope)

    run = fn ->
      RecurringInvoicesWorker.perform(%Oban.Job{args: %{"organization_id" => scope.tenant}})
    end

    organization = set_plan!(scope, :free)
    assert :ok = run.()
    assert length(open(scope)) == length(rest)

    Ash.Seed.update!(organization, %{billing_plan: :mini})
    assert :ok = run.()
    assert :ok = run.()
    assert length(open(scope)) == length(rest) + 1
    assert Enum.all?(open(scope), &(not Date.after?(&1.issue_date, Occurrences.horizon())))

    Invoicing.finish_recurring_invoice!(cycle, scope: scope)
    assert :ok = run.()
    assert open(scope) == []
  end

  test "another company and a reader cannot touch it, and the free plan starts none", %{
    scope: scope,
    cycle: cycle
  } do
    reader = scope.tenant |> user_in_org_fixture(%{role: :invoicing}) |> Scope.new!(scope.tenant)

    assert {:error, %Forbidden{}} =
             Invoicing.pause_recurring_invoice(cycle, scope: reader)

    other = company!(:free)
    assert Invoicing.list_recurring_invoices!(scope: other) == []
    assert {:error, %Forbidden{}} = start(other, Ash.UUIDv7.generate())
  end

  defp company!(plan) do
    admin = admin_fixture(%{plan: plan})
    scope = Scope.new!(admin, admin.member.organization_id)
    update_organization!(scope, %{address: "ul. Testowa 1, 00-001 Warszawa"})
    scope
  end

  defp set_plan!(scope, plan), do: update_organization!(scope, %{billing_plan: plan})

  defp update_organization!(scope, changes),
    do: scope.tenant |> Core.get_organization!(scope: scope) |> Ash.Seed.update!(changes)

  defp open(scope), do: Invoicing.list_expected_invoices!(%{open: true}, scope: scope, page: false)

  defp start!(scope) do
    invoice = Invoicing.draft_sales_invoice!(%{input: Map.merge(buyer(), dates())}, scope: scope)
    {:ok, cycle} = start(scope, invoice.id)
    cycle
  end

  defp start(scope, invoice_id) do
    Invoicing.start_recurring_invoice(
      Map.merge(buyer(), %{issue_date: LocalDate.today(), payment_days: 14}),
      invoice_id,
      %{rhythm: :monthly, issue_day: LocalDate.today().day},
      scope: scope
    )
  end

  defp dates do
    today = LocalDate.today()
    %{ksef_invoice_kind: :vat, sale_date: today, due_date: Date.add(today, 14)}
  end

  defp buyer do
    %{
      buyer_type: :company,
      buyer_full_name: "Acme Sp. z o.o.",
      buyer_id: "5261040828",
      buyer_address: "ul. Polna 1, 00-001 Warszawa",
      seller_account_number: "61109010140000071219812874",
      sales_invoice_items: [line("Care", "1000")]
    }
  end

  defp line(name, price), do: %{name: name, quantity: 1, unit: "szt.", unit_price: price, vat_rate: "23"}
end
