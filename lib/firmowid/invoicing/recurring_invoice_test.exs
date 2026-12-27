defmodule Firmowid.Invoicing.RecurringInvoiceTest do
  @moduledoc "What a cycle does with its occurrences."
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures

  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.RecurringInvoice.MonthInName
  alias Firmowid.Invoicing.RecurringInvoice.Occurrences
  alias Firmowid.Invoicing.RecurringInvoice.Schedule
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.Invoicing.Workers.RecurringInvoicesWorker
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias FirmowidWeb.Inbox.Utilities.Queue.ExpectedInvoices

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

  test "issuing the wizard's invoice starts its cycle, once and with the month moving", %{
    scope: scope
  } do
    today = LocalDate.today()
    # One month written out, the other already as a mark.
    name = MonthInName.fill("Care, [miesiąc]", today) <> ", [poprzedni miesiąc]"
    pattern = "Care, [miesiąc], [poprzedni miesiąc]"

    wizard =
      %{organization_id: scope.tenant, ksef_invoice_kind: :vat}
      |> WizardState.create!(scope: scope)
      |> WizardState.update_counterparty!(
        buyer()
        |> Map.take([:buyer_type, :buyer_full_name, :buyer_id, :buyer_address])
        |> Map.put(:buyer_country, "PL"),
        scope: scope
      )
      |> WizardState.update_items!(
        %{currency: "PLN", items: [Map.put(line(name, "1000"), :index, 0)]},
        scope: scope
      )
      |> WizardState.update_payment!(
        %{
          sale_date: today,
          due_date: Date.add(today, 14),
          payment_method: :transfer,
          seller_account_number: "61109010140000071219812874",
          repeat_rhythm: :quarterly,
          repeat_day: today.day
        },
        scope: scope
      )

    invoice = WizardState.issue!(wizard.id, %{draft: true}, scope: scope)

    [cycle] = scope |> cycles() |> Enum.filter(&(&1.rhythm == :quarterly))
    occurrences = Enum.filter(all(scope), &(&1.recurring_invoice_id == cycle.id))

    assert [%{sales_invoice_id: id} | planned] = occurrences
    assert id == invoice.id
    assert cycle.payment_days == 14

    invoice = Ash.load!(invoice, :sales_invoice_items, scope: scope)
    assert [%{name: first_name}] = invoice.sales_invoice_items
    assert first_name == MonthInName.fill(pattern, today)

    assert [%{items: [%{name: next_name}], issue_date: next_date}] = planned
    assert next_name == MonthInName.fill(pattern, next_date)
  end

  test "a forecast is issued in one step, once, with the next number and dates counted from today",
       %{scope: scope} do
    accept_ksef_submissions!(scope.tenant)
    [occurrence | _later] = open(scope)
    today = LocalDate.today()

    [number | _] =
      Invoicing.get_next_numbers_for_series(today, [scope: scope], buyer_type: :company)

    # What the person saw has to be what goes to KSeF.
    seen = %{seen_updated_at: DateTime.shift(occurrence.updated_at, second: -1)}

    assert {:error, %Invalid{}} =
             Invoicing.issue_expected_invoice(occurrence.id, seen, scope: scope)

    seen = %{seen_updated_at: occurrence.updated_at}
    assert {:ok, invoice} = Invoicing.issue_expected_invoice(occurrence.id, seen, scope: scope)

    assert {invoice.invoice_number, invoice.issue_date, invoice.due_date} ==
             {number, today, Date.add(today, 14)}

    assert Money.equal?(invoice.amount, occurrence.amount)

    assert {:error, %Invalid{}} =
             Invoicing.issue_expected_invoice(occurrence.id, scope: scope)

    refute occurrence.id in Enum.map(open(scope), & &1.id)

    reader = scope.tenant |> user_in_org_fixture(%{role: :invoicing}) |> Scope.new!(scope.tenant)
    [next | _] = open(scope)

    assert {:error, %Forbidden{}} =
             Invoicing.issue_expected_invoice(next.id, scope: reader)
  end

  test "a person skips an occurrence, as a deleted one would come back", %{scope: scope} do
    [occurrence | _] = open(scope)

    assert {:error, %Invalid{}} =
             Invoicing.destroy_expected_invoice(occurrence, scope: scope)

    Invoicing.skip_expected_invoice!(occurrence, scope: scope)
    :ok = RecurringInvoicesWorker.perform(%Oban.Job{args: %{"organization_id" => scope.tenant}})
    refute occurrence.period in Enum.map(open(scope), & &1.period)
  end

  test "moving the day of issue into the past keeps this month's invoice to be issued", %{
    scope: scope,
    cycle: cycle
  } do
    today = LocalDate.today()
    period = Date.beginning_of_month(today)
    [occurrence | _] = open(scope)
    occurrence = %{occurrence | issue_date: today, period: period}
    cycle = %{cycle | issue_date: Date.shift(period, month: -1), issue_day: 1}

    assert {:follow, ^period, _occurrence} = cycle |> Occurrences.plan([occurrence]) |> hd()
  end

  test "a change applies from its day on, also after the next daily run", %{
    scope: scope,
    cycle: cycle
  } do
    [earlier, later | _] = open(scope)

    {:ok, cycle} =
      Invoicing.update_recurring_invoice(
        cycle,
        %{payment_days: 30},
        %{changes_from: later.issue_date},
        scope: scope
      )

    Invoicing.refresh_recurring_invoice!(cycle, scope: scope)
    assert Invoicing.get_expected_invoice!(earlier.id, scope: scope).payment_days == 14
    assert Invoicing.get_expected_invoice!(later.id, scope: scope).payment_days == 30

    # Nor does a denser rhythm add an invoice before that day.
    without_earlier = Enum.reject(all(scope), &(&1.id == earlier.id))
    steps = Occurrences.plan(cycle, without_earlier)
    refute Enum.any?(steps, fn {_action, period, _occurrence} -> period == earlier.period end)
  end

  test "a pause hides the occurrences and skips what falls in it, not what was already overdue",
       %{
         scope: scope,
         cycle: cycle
       } do
    [overdue, missed | _] = open(scope)
    today = LocalDate.today()
    Ash.Seed.update!(overdue, %{issue_date: Date.add(today, -9)})
    Ash.Seed.update!(missed, %{issue_date: Date.add(today, -2)})

    cycle = Invoicing.pause_recurring_invoice!(cycle, scope: scope)
    assert open(scope) == []
    cycle = Ash.Seed.update!(cycle, %{paused_on: Date.add(today, -5)})
    Invoicing.resume_recurring_invoice!(cycle, scope: scope)

    ids = Enum.map(open(scope), & &1.id)
    assert overdue.id in ids
    refute missed.id in ids
  end

  test "nothing is issued from a paused cycle, and an ended one stays ended", %{
    scope: scope,
    cycle: cycle
  } do
    accept_ksef_submissions!(scope.tenant)
    [occurrence, skipped | _] = open(scope)
    wizard = WizardState.create_from_expected_invoice!(occurrence.id, scope: scope)
    Invoicing.skip_expected_invoice!(skipped, scope: scope)
    cycle = Invoicing.pause_recurring_invoice!(cycle, scope: scope)

    assert {:error, %Invalid{}} = Invoicing.issue_expected_invoice(occurrence.id, scope: scope)
    assert {:error, _paused} = WizardState.issue(wizard.id, %{draft: true}, scope: scope)

    Invoicing.finish_recurring_invoice!(cycle, scope: scope)
    assert [%{sales_invoice_id: issued}] = all(scope)
    assert issued
  end

  test "an automatic cycle issues each invoice on its day, once, and nothing from before", %{
    scope: scope,
    cycle: cycle
  } do
    accept_ksef_submissions!(scope.tenant)
    today = LocalDate.today()
    [overdue, due, later] = open(scope)
    Ash.Seed.update!(due, %{issue_date: today})
    run!(scope)
    assert length(open(scope)) == 3

    cycle = Invoicing.update_recurring_invoice!(cycle, %{}, %{automatic: true}, scope: scope)
    Ash.Seed.update!(due, %{issue_date: today})
    Ash.Seed.update!(overdue, %{issue_date: Date.add(today, -1)})

    set_plan!(scope, :free)
    run!(scope)
    assert length(open(scope)) == 3

    set_plan!(scope, :mini)
    run!(scope)
    run!(scope)

    assert Enum.map(open(scope), & &1.id) == [overdue.id, later.id]
    issued = Invoicing.get_expected_invoice!(due.id, scope: scope, load: [:sales_invoice])
    assert issued.issued_automatically
    assert issued.sales_invoice.issue_date == today
    assert issued.sales_invoice.invoice_number

    [item] = Enum.filter(inbox(scope), &(&1.section == :info))
    assert item.title =~ issued.sales_invoice.invoice_number

    cycle = Invoicing.update_recurring_invoice!(cycle, %{}, %{automatic: false}, scope: scope)
    assert cycle.automatic_from == nil
  end

  test "an invoice that cannot be issued automatically waits for a person with the reason", %{
    scope: scope,
    cycle: cycle
  } do
    Invoicing.update_recurring_invoice!(cycle, %{}, %{automatic: true}, scope: scope)
    [due | _] = open(scope)
    Ash.Seed.update!(due, %{issue_date: LocalDate.today()})

    # KSeF is not connected.
    run!(scope)
    failed = Invoicing.get_expected_invoice!(due.id, scope: scope)
    assert [%{"message" => _reason}] = failed.issue_failure
    assert [%{id: "expected-invoice-failure-" <> _id}] = inbox(scope)

    # The refused one is tried again the next night.
    accept_ksef_submissions!(scope.tenant)
    run!(scope)
    issued = Invoicing.get_expected_invoice!(due.id, scope: scope)
    assert issued.sales_invoice_id
    assert issued.issue_failure == nil
  end

  test "automatic issuing leaves to a person what is old or was already taken over", %{
    scope: scope,
    cycle: cycle
  } do
    accept_ksef_submissions!(scope.tenant)
    today = LocalDate.today()
    cycle = Invoicing.update_recurring_invoice!(cycle, %{}, %{automatic: true}, scope: scope)
    cycle = Ash.Seed.update!(cycle, %{automatic_from: Date.add(today, -60)})
    [old, taken, late] = open(scope)
    Ash.Seed.update!(old, %{issue_date: Date.add(today, -30)})
    Ash.Seed.update!(taken, %{issue_date: today})
    Ash.Seed.update!(late, %{issue_date: Date.add(today, -1)})

    %{expected_invoice_id: taken.id}
    |> Invoicing.create_invoice_draft_from_expected_invoice!(scope: scope)
    |> Invoicing.destroy_sales_invoice!(scope: scope)

    # The job still holds the cycle from before a person took over.
    by_hand = Invoicing.update_recurring_invoice!(cycle, %{}, %{automatic: false}, scope: scope)
    actor = %SystemActor{org_id: scope.tenant, role: :recurring_invoicer}
    assert [] = Occurrences.issue_due(cycle, actor: actor, tenant: scope.tenant)
    assert Enum.all?(all(scope), &is_nil(&1.issue_failure))

    assert late.id in Enum.map(open(scope), & &1.id)

    Ash.Seed.update!(by_hand, %{automatic_from: cycle.automatic_from})
    run!(scope)
    assert Enum.sort(Enum.map(open(scope), & &1.id)) == Enum.sort([old.id, taken.id])
  end

  test "an automatic invoice takes the default account of its currency", %{
    scope: scope,
    cycle: cycle
  } do
    accept_ksef_submissions!(scope.tenant)

    account =
      bank_account_fixture_for_organization!(scope.tenant, %{is_default: true, currency: "PLN"})

    Invoicing.update_recurring_invoice!(
      cycle,
      %{},
      %{automatic: true, cleared: [:seller_account_number]},
      scope: scope
    )

    [due | _] = open(scope)
    Ash.Seed.update!(due, %{issue_date: LocalDate.today()})
    run!(scope)

    issued = Invoicing.get_expected_invoice!(due.id, scope: scope, load: [:sales_invoice])
    assert issued.issue_failure == nil
    assert issued.sales_invoice.seller_account_number == account.iban
  end

  defp run!(scope), do: :ok = RecurringInvoicesWorker.perform(%Oban.Job{args: %{"organization_id" => scope.tenant}})

  defp inbox(scope), do: ExpectedInvoices.items(scope, LocalDate.today())

  defp all(scope), do: Invoicing.list_expected_invoices!(%{}, scope: scope, page: false)
  defp cycles(scope), do: Invoicing.list_recurring_invoices!(scope: scope)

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
