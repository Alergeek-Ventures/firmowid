# credo:disable-for-this-file ExDNA.Credo
defmodule FirmowidWeb.Invoicing.Transactions.Views.ShowTest do
  @moduledoc false
  use FirmowidWeb.ConnCase

  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures, only: [seed_sales_invoice!: 2]
  import Phoenix.LiveViewTest

  alias Firmowid.Analysis
  alias Firmowid.Blobs.Blob
  alias Firmowid.Core
  alias Firmowid.Core.Member
  alias Firmowid.Delegations.Delegation
  alias Firmowid.Delegations.DelegationExpense
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CostInvoiceTransaction
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Payroll.UserEmploymentContract
  alias Firmowid.Payroll.UserSalary
  alias Firmowid.Scope
  alias Firmowid.Taxes.Forecast.Documents
  alias Firmowid.Timetracker.HoursRecord
  alias Firmowid.Timetracker.Project
  alias Firmowid.Timetracker.Session
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  describe "a transfer whose title names several invoices" do
    @numbers ["1234563218-20270104-6310EC800000-DA", "1234563218-20270105-62EAFD400000-B3"]

    setup %{conn: conn} do
      admin = admin_fixture()

      admin.member.organization_id
      |> Core.get_organization!(authorize?: false)
      |> Ash.Seed.update!(%{nip: "1234563218"})

      transaction =
        transaction_fixture!(admin, %{
          amount: Money.new!(:PLN, "200.00"),
          booking_date: Date.utc_today(),
          value_date: Date.utc_today(),
          remittance_information_unstructured: Enum.join(@numbers, " ")
        })

      %{
        conn: log_in_user(conn, admin),
        admin: admin,
        scope: Scope.new!(admin, admin.member.organization_id),
        transaction: transaction
      }
    end

    test "settles them when it pays less and the user agrees", context do
      invoices = Enum.map(@numbers, &named_invoice!(&1, context.scope))
      {:ok, view, _html} = live(context.conn, ~p"/transakcje/#{context.transaction.id}")

      for invoice <- invoices, do: assert(has_element?(view, "#collective-invoice-#{invoice.id}"))
      [paid, partly_paid] = invoices
      assert has_element?(view, "#collective-invoice-#{partly_paid.id}", "77,00")

      view |> element("#settle-collective") |> render_click()

      assert has_element?(view, "#transaction-matching[data-state=matched]")
      assert has_element?(view, "#paid-invoice-status-#{paid.id}", "Zapłacono")
      assert has_element?(view, "#paid-invoice-status-#{partly_paid.id}", ~r/46\szł/u)
      assert linked_ids(context) == Enum.sort(Enum.map(invoices, & &1.id))
    end

    test "settles only the invoices the user saw that still wait", context do
      [first, second] = @numbers
      [gone, seen] = Enum.map([first, second], &named_invoice!(&1, context.scope))
      {:ok, view, _html} = live(context.conn, ~p"/transakcje/#{context.transaction.id}")
      Ash.Seed.update!(gone, %{skip_invoicing: true})

      view |> element("#settle-collective") |> render_click()

      assert linked_ids(context) == [seen.id]
      assert has_element?(view, "#matched-invoice-#{gone.id}")
    end

    test "does not settle an invoice that appeared after the page opened", context do
      [first, second] = @numbers
      seen = named_invoice!(first, context.scope)
      {:ok, view, _html} = live(context.conn, ~p"/transakcje/#{context.transaction.id}")
      named_invoice!(second, context.scope)

      view |> element("#settle-collective") |> render_click()

      assert linked_ids(context) == [seen.id]
    end

    test "shows the numbers Firmowid does not know, also after settling the rest", context do
      [known, unknown] = @numbers
      {:ok, view, _html} = live(context.conn, ~p"/transakcje/#{context.transaction.id}")
      for number <- @numbers, do: assert(has_element?(view, "#collective-missing-#{number}"))
      refute has_element?(view, "#settle-collective")

      invoice = named_invoice!(known, context.scope, "162.60")
      {:ok, view, _html} = live(context.conn, ~p"/transakcje/#{context.transaction.id}")
      refute has_element?(view, "#invoice-suggestion-#{invoice.id}")
      view |> element("#settle-collective") |> render_click()

      assert linked_ids(context) == [invoice.id]
      assert has_element?(view, "#collective-missing-#{unknown}")
    end

    test "still offers other invoices when the named ones are settled", context do
      for number <- @numbers,
          do: number |> named_invoice!(context.scope) |> Ash.Seed.update!(%{skip_invoicing: true})

      other = named_invoice!("1234563218-20270106-62EAFD400000-B4", context.scope, "162.60")
      {:ok, view, _html} = live(context.conn, ~p"/transakcje/#{context.transaction.id}")

      refute has_element?(view, "#settle-collective")
      assert has_element?(view, "#invoice-suggestion-#{other.id}")
      assert has_element?(view, "#more-options #find-invoice")
    end

    test "says nothing about them when it was matched to an expected payment", context do
      Enum.each(@numbers, &named_invoice!(&1, context.scope))

      expected =
        Ash.Seed.seed!(ExpectedTransaction, %{
          organization_id: context.scope.tenant,
          date: Date.utc_today(),
          amount: Money.new!(:PLN, "200.00"),
          description: "Zaliczka"
        })

      Ash.Seed.seed!(ExpectedTransaction.Fulfilment, %{
        organization_id: context.scope.tenant,
        expected_transaction_id: expected.id,
        transaction_id: context.transaction.id
      })

      {:ok, view, _html} = live(context.conn, ~p"/transakcje/#{context.transaction.id}")
      refute has_element?(view, "#paid-invoices")
    end

    test "uses an overpayment for the client's next invoice, and undoes it all with its parts",
         context do
      paid = named_invoice!("1234563218-20270107-62EAFD400000-B5", context.scope)
      next = named_invoice!("1234563218-20270108-62EAFD400000-B6", context.scope)

      Invoicing.connect_sales_invoice_transactions!(paid, [context.transaction.id], scope: context.scope)

      {:ok, view, _html} = live(context.conn, ~p"/transakcje/#{context.transaction.id}")
      assert has_element?(view, "#overpayment", "77,00")

      view |> element("#overpayment-invoice-#{next.id} button") |> render_click()
      refute has_element?(view, "#overpayment")
      assert has_element?(view, "#paid-invoice-status-#{next.id}", ~r/46\szł/u)

      render_click(view, "unlink_all", %{})
      assert linked_ids(context) == []
      render_click(view, "undo_unlink", %{})
      assert has_element?(view, "#paid-invoice-status-#{next.id}", ~r/46\szł/u)
    end

    test "links the transfer that gave an overpayment back", context do
      paid = named_invoice!("1234563218-20270107-62EAFD400000-B5", context.scope)
      Ash.Seed.update!(context.transaction, %{debtor_name: "Klient Sp. z o.o."})

      Invoicing.connect_sales_invoice_transactions!(paid, [context.transaction.id], scope: context.scope)

      refund =
        transaction_fixture!(context.admin, %{
          amount: Money.new!(:PLN, "-77.00"),
          booking_date: Date.utc_today(),
          value_date: Date.utc_today(),
          creditor_name: "Klient Sp. z o.o."
        })

      {:ok, view, _html} = live(context.conn, ~p"/transakcje/#{refund.id}")
      view |> element("#refund-suggestion-#{context.transaction.id} button") |> render_click()
      assert has_element?(view, "#transaction-matching[data-state=refund]")

      {:ok, overpaid, _html} = live(context.conn, ~p"/transakcje/#{context.transaction.id}")
      refute has_element?(overpaid, "#overpayment")
      assert has_element?(overpaid, "#refund-transfer-#{refund.id}")
    end

    defp linked_ids(%{transaction: transaction, scope: scope}),
      do:
        transaction
        |> Ash.load!(:sales_invoices, scope: scope)
        |> Map.fetch!(:sales_invoices)
        |> Enum.map(& &1.id)
        |> Enum.sort()

    # Invoices due the same day are paid in the order of their numbers, so the number follows the
    # day in the KSeF number instead of a counter, whose digits may grow between two invoices.
    defp named_invoice!(ksef_number, scope, net \\ "100.00") do
      day = String.slice(ksef_number, 17, 2)

      seed_sales_invoice!(
        %{
          invoice_number: "FV/#{day}/2027",
          issue_date: Date.add(Date.utc_today(), -6),
          sale_date: Date.add(Date.utc_today(), -6),
          due_date: Date.add(Date.utc_today(), 8),
          currency: "PLN",
          invoice_type: :poland,
          ksef_invoice_kind: :vat,
          ksef_number: ksef_number,
          buyer_full_name: "Klient Sp. z o.o.",
          locked_at: DateTime.utc_now(:second),
          sales_invoice_items: [
            %{
              name: "Usługa",
              quantity: Decimal.new(1),
              unit: "szt.",
              unit_price: Decimal.new(net),
              vat_rate: "23"
            }
          ]
        },
        scope: scope
      )
    end
  end

  test "matches a net payout alternative using the contract from the salary month", %{conn: conn} do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    project =
      Ash.Seed.seed!(Project, %{name: "Net salary", organization_id: scope.tenant})

    seed_salary_months!(admin, project, [{~D[2025-12-01], 100}])

    seed_salary_contract!(admin, :uz, ~D[2025-01-01])
    seed_salary_contract!(admin, :uop, ~D[2026-01-01])

    # 7,223.34 is outside the former 20% window around 10,000 gross.
    transaction = transaction_fixture!(admin, %{amount: Money.new!(:PLN, "-7223.34")})

    assert %{suggestions: [%{payout_variant: :uz_social, difference: difference}]} =
             Finances.suggest_transaction_salaries!(transaction.id, scope: scope)

    assert Money.zero?(difference)

    # The health-only alternative is preferred when its amount is closer.
    alternative = transaction_fixture!(admin, %{amount: Money.new!(:PLN, -8140)})

    assert %{suggestions: [%{payout_variant: :uz_health, difference: difference}]} =
             Finances.suggest_transaction_salaries!(alternative.id, scope: scope)

    assert Money.zero?(difference)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/transakcje/#{alternative.id}")
    candidate = "#salary-suggestion-#{admin.member.id}-2025-12-01"
    assert has_element?(view, candidate, "Zlecenie — tylko zdrowotna")
    view |> element("#{candidate} button", "Potwierdź") |> render_click()
    assert has_element?(view, "#salary-confirmation", "Zlecenie — tylko zdrowotna")
    assert has_element?(view, "#salary-confirmation", "Brutto")
    assert has_element?(view, "#salary-confirmation", "Szacowana kwota na rękę")

    # The payroll amounts stay with administrators.
    accountant = user_in_org_fixture(scope.tenant, %{role: :accountant})

    {:ok, accountant_view, _html} =
      conn |> log_in_user(accountant) |> live(~p"/transakcje/#{alternative.id}")

    assert has_element?(accountant_view, "#salary-confirmation")
    refute has_element?(accountant_view, "#salary-confirmation", "Brutto")
    refute has_element?(accountant_view, "#salary-confirmation", "Szacowana kwota na rękę")

    assert [%{expected_amount: gross, payout_estimates: estimates}] =
             Finances.list_monthly_salaries!(~D[2025-12-01], scope: scope)

    assert gross == Money.new!(:PLN, 10_000)
    assert Enum.map(estimates, & &1.variant) == [:uz_health, :uz_social]
  end

  test "matches the advance and the returned rest of a business trip, which stay costs", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    employee = user_in_org_fixture(scope.tenant, %{role: :employee})
    member = Ash.Seed.update!(employee.member, %{name: "Jan Kowalski"})

    trip = delegation_fixture!(member, %{status: :complete, advance_amount: Money.new(:PLN, 500)})
    # A trip of the same person whose settlement is still being prepared expects only its advance.
    open =
      delegation_fixture!(member, %{status: :in_progress, advance_amount: Money.new(:PLN, 600)})

    advance =
      transaction_fixture!(admin, %{creditor_name: "KOWALSKI JAN", amount: Money.new(:PLN, -500)})

    returned =
      transaction_fixture!(admin, %{
        creditor_name: "Firmowid Sp. z o.o.",
        debtor_name: "Jan Kowalski",
        amount: Money.new(:PLN, 80),
        booking_date: ~D[2026-01-20]
      })

    salary =
      transaction_fixture!(admin, %{creditor_name: "Jan Kowalski", amount: Money.new(:PLN, -8000)})

    namesake =
      transaction_fixture!(admin, %{creditor_name: "Jan Nowak", amount: Money.new(:PLN, -100)})

    # The exact amount comes first. A salary-sized transfer or a namesake's is no trip's payment.
    assert [
             %{delegation_id: first, payment: :advance},
             %{delegation_id: second, payment: :advance}
           ] =
             Finances.suggest_transaction_delegations!(advance.id, scope: scope).suggestions

    assert {first, second} == {trip.id, open.id}
    assert Finances.suggest_transaction_delegations!(salary.id, scope: scope).suggestions == []
    assert Finances.suggest_transaction_delegations!(namesake.id, scope: scope).suggestions == []

    admin_conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(admin_conn, ~p"/transakcje/#{advance.id}")
    view |> element("#delegation-suggestion-#{trip.id}-advance button") |> render_click()
    assert has_element?(view, "#delegation-confirmation", "Jan Kowalski")

    {:ok, view, _html} = live(admin_conn, ~p"/transakcje/#{returned.id}")
    view |> element("#delegation-suggestion-#{trip.id}-settlement button") |> render_click()
    assert has_element?(view, "#delegation-confirmation", "Wyjazd do klienta")

    # Each part has one transfer, in the direction the trip expects.
    for {transaction, payment} <- [{salary, :advance}, {salary, :settlement}] do
      assert {:error, _taken_or_wrong_direction} =
               Finances.connect_transaction_delegation(
                 transaction,
                 %{delegation_id: trip.id, delegation_payment: payment},
                 scope: scope
               )
    end

    # The trip costs 420: the advance less what came back.
    organization = Core.get_organization!(scope.tenant, scope: scope)
    documents = Documents.read(2026, scope: scope)

    costs =
      for %{side: :cost, amount: amount} <-
            Documents.income_entries(documents, organization, scope),
          do: amount

    assert Decimal.eq?(Enum.reduce(costs, 0, &Decimal.add/2), 420)

    entries = Analysis.get_organization_entries(~D[2026-01-01], ~D[2026-01-31], scope)

    assert Enum.sort(Enum.map(entries.transactions, & &1.id)) ==
             Enum.sort([advance.id, returned.id])

    assert {_entry, {:transport, :certain}} =
             entries
             |> Analysis.categorize_entries(scope)
             |> Map.fetch!({:transaction, advance.id})

    # Only administrators see whose trip it was and may change it.
    accountant = user_in_org_fixture(scope.tenant, %{role: :accountant})

    {:ok, accountant_view, _html} =
      conn |> log_in_user(accountant) |> live(~p"/transakcje/#{advance.id}")

    assert has_element?(accountant_view, "#delegation-confirmation")
    refute has_element?(accountant_view, "#delegation-confirmation", "Wyjazd do klienta")
    refute has_element?(accountant_view, "#disconnect-delegation")

    assert {:error, %Ash.Error.Forbidden{}} =
             Finances.disconnect_transaction_delegation(advance, %{}, scope: Scope.new!(accountant, scope.tenant))

    view |> element("#disconnect-delegation") |> render_click()
    assert has_element?(view, "#delegation-suggestion-#{trip.id}-settlement")

    assert Finances.get_transaction!(returned.id, load: [:reconciliation_status], scope: scope).reconciliation_status ==
             :pending
  end

  test "only proposes submitted unassigned salary months while preserving manual assignment", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    project =
      Ash.Seed.seed!(Project, %{
        name: "Submitted salary hours",
        organization_id: admin.member.organization_id
      })

    seed_salary_months!(
      admin,
      project,
      [{~D[2025-10-01], 10}, {~D[2025-11-01], 10}, {~D[2025-12-01], 10}],
      false
    )

    seed_hours_record!(admin, ~D[2025-11-01], 10, :withdrawn)
    submitted = seed_hours_record!(admin, ~D[2025-12-01], 10, :submitted)

    first = transaction_fixture!(admin, %{amount: Money.new!(:PLN, -1000)})
    second = transaction_fixture!(admin, %{amount: Money.new!(:PLN, -1000)})
    conn = log_in_user(conn, admin)
    {:ok, first_view, html} = live(conn, ~p"/transakcje/#{first.id}")

    assert salary_candidate_ids(html) == ["salary-suggestion-#{admin.member.id}-2025-12-01"]

    first_view
    |> element("#salary-suggestion-#{admin.member.id}-2025-12-01 button", "Potwierdź")
    |> render_click()

    {:ok, second_view, _html} = live(conn, ~p"/transakcje/#{second.id}")
    refute has_element?(second_view, "#salary-suggestions")

    first_view |> element("#disconnect-salary") |> render_click()
    Ash.Seed.update!(submitted, %{submission_status: :withdrawn})

    {:ok, second_view, _html} = live(conn, ~p"/transakcje/#{second.id}")
    refute has_element?(second_view, "#salary-suggestions")

    assigned =
      Finances.connect_transaction_salary!(
        second,
        %{salary_user_id: admin.id, salary_month: ~D[2025-12-01]},
        scope: scope
      )

    assert assigned.salary_month == ~D[2025-12-01]
    assert assigned.salary_user_id == admin.id
  end

  test "restores a skipped transfer and assigns a salary once, repeatably, without overwriting" do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    project =
      Ash.Seed.seed!(Project, %{
        name: "Salary hours",
        organization_id: admin.member.organization_id
      })

    seed_salary_months!(admin, project, [{~D[2025-12-01], 10}])

    skipped =
      transaction_fixture!(admin, %{amount: Money.new!(:PLN, -1000), skip_invoicing: true})

    other = transaction_fixture!(admin, %{amount: Money.new!(:PLN, -1000)})
    december = %{salary_user_id: admin.id, salary_month: ~D[2025-12-01]}

    assert %{suggestions: [%{user_id: user_id, month: ~D[2025-12-01]}], reason: nil} =
             Finances.suggest_transaction_salaries!(skipped.id, scope: scope)

    assert user_id == admin.id
    assert {:error, _} = Finances.connect_transaction_salary(skipped, december, scope: scope)

    restored = Finances.restore_transaction_for_matching!(skipped, scope: scope)

    assert Finances.restore_transaction_for_matching!(restored, scope: scope).skip_invoicing ==
             false

    assigned = Finances.connect_transaction_salary!(restored, december, scope: scope)

    assert Finances.connect_transaction_salary!(assigned, december, scope: scope).salary_month ==
             ~D[2025-12-01]

    assert {:error, _} = Finances.restore_transaction_for_matching(assigned, scope: scope)

    assert {:error, error} = Finances.connect_transaction_salary(other, december, scope: scope)
    assert Exception.message(error) =~ skipped.id

    assert %{suggestions: [], reason: :salaries_already_paid} =
             Finances.suggest_transaction_salaries!(other.id, scope: scope)

    assert [
             %{connected_transaction_id: connected_id, hours_submission_status: :submitted} =
               salary
           ] =
             Finances.list_monthly_salaries!(~D[2025-12-15], scope: scope)

    assert connected_id == skipped.id
    assert salary.expected_amount == Money.new!(:PLN, 1000)
  end

  test "repeating an assignment by member succeeds without changes" do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    transaction = transaction_fixture!(admin, %{amount: Money.new!(:PLN, -1000)})
    december = %{salary_member_id: admin.member.id, salary_month: ~D[2025-12-01]}

    project = Ash.Seed.seed!(Project, %{name: "Repeated salary", organization_id: scope.tenant})
    seed_salary_months!(admin, project, [{~D[2025-12-01], 10}])

    assigned = Finances.connect_transaction_salary!(transaction, december, scope: scope)
    assert assigned.salary_member_id == admin.member.id

    assert %{salary_member_id: member_id, salary_month: ~D[2025-12-01]} =
             Finances.connect_transaction_salary!(assigned, december, scope: scope)

    assert member_id == admin.member.id
  end

  test "an empty member id falls back to the named account" do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    transaction = transaction_fixture!(admin, %{amount: Money.new!(:PLN, -1000)})

    project = Ash.Seed.seed!(Project, %{name: "Empty member id", organization_id: scope.tenant})
    seed_salary_months!(admin, project, [{~D[2025-12-01], 10}])

    assert %{salary_member_id: member_id} =
             Finances.connect_transaction_salary!(
               transaction,
               %{
                 salary_member_id: nil,
                 salary_user_id: admin.id,
                 salary_month: ~D[2025-12-01]
               },
               scope: scope
             )

    assert member_id == admin.member.id
  end

  test "still suggests the salary of an employee whose account was closed", %{conn: conn} do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    employee =
      user_in_org_fixture(admin.member.organization_id, %{
        role: :employee,
        name: "Zamknięta Ola"
      })

    project =
      Ash.Seed.seed!(Project, %{
        name: "Detached salary hours",
        organization_id: admin.member.organization_id
      })

    seed_salary_months!(employee, project, [{~D[2025-12-01], 10}])

    capture_log(fn ->
      assert :ok =
               Core.destroy_user(employee,
                 actor: with_session_claims(employee)
               )
    end)

    transaction = transaction_fixture!(admin, %{amount: Money.new!(:PLN, -1000)})

    assert %{
             suggestions: [
               %{member_id: member_id, user_id: nil, month: ~D[2025-12-01]}
             ],
             reason: nil
           } = Finances.suggest_transaction_salaries!(transaction.id, scope: scope)

    assert member_id == employee.member.id

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/transakcje/#{transaction.id}")

    assert salary_candidate_ids(html) == [
             "salary-suggestion-#{employee.member.id}-2025-12-01"
           ]

    assert html =~ "Zamknięta Ola"
  end

  test "an account-only assignment cannot silently keep another member's salary", %{conn: _conn} do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    other =
      user_in_org_fixture(admin.member.organization_id, %{role: :employee, name: "Inna Osoba"})

    project =
      Ash.Seed.seed!(Project, %{name: "Salary reassignment", organization_id: scope.tenant})

    seed_salary_months!(admin, project, [{~D[2025-12-01], 10}])

    transaction = transaction_fixture!(admin, %{amount: Money.new!(:PLN, -1000)})

    assigned =
      Finances.connect_transaction_salary!(
        transaction,
        %{salary_user_id: admin.id, salary_month: ~D[2025-12-01]},
        scope: scope
      )

    assert {:error, _error} =
             Finances.connect_transaction_salary(
               assigned,
               %{salary_user_id: other.id, salary_month: ~D[2025-12-01]},
               scope: scope
             )

    assert Finances.get_transaction!(assigned.id, scope: scope).salary_user_id == admin.id
  end

  test "stops suggesting a detached employee's salary after the month of their account closure",
       %{conn: _conn} do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    employee =
      user_in_org_fixture(admin.member.organization_id, %{
        role: :employee,
        name: "Zamknięta Ola"
      })

    project =
      Ash.Seed.seed!(Project, %{name: "Detached salary months", organization_id: scope.tenant})

    seed_salary_months!(employee, project, [{~D[2025-12-01], 10}, {~D[2026-01-01], 10}])

    capture_log(fn ->
      assert :ok =
               Core.destroy_user(employee, actor: with_session_claims(employee))
    end)

    member =
      Ash.Seed.update!(
        Firmowid.Repo.get!(Member, employee.member.id),
        %{archived_at: ~D[2025-12-15]}
      )

    december =
      transaction_fixture!(admin, %{
        amount: Money.new!(:PLN, -1000),
        booking_date: ~D[2025-12-20],
        value_date: ~D[2025-12-20]
      })

    assert %{suggestions: [%{month: ~D[2025-12-01]}], reason: nil} =
             Finances.suggest_transaction_salaries!(
               december.id,
               %{salary_month: ~D[2025-12-01], salary_member_id: member.id},
               scope: scope
             )

    january =
      transaction_fixture!(admin, %{
        amount: Money.new!(:PLN, -1000),
        booking_date: ~D[2026-01-20],
        value_date: ~D[2026-01-20]
      })

    assert %{suggestions: [], reason: :no_salaries} =
             Finances.suggest_transaction_salaries!(
               january.id,
               %{salary_month: ~D[2026-01-01], salary_member_id: member.id},
               scope: scope
             )

    assert [] = Finances.list_monthly_salaries!(~D[2026-01-15], scope: scope)
  end

  test "an archived employee's past salary months do not change when their account closes" do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    employee =
      user_in_org_fixture(admin.member.organization_id, %{
        role: :employee,
        name: "Archiwalna Ala"
      })

    project =
      Ash.Seed.seed!(Project, %{name: "Archived salary months", organization_id: scope.tenant})

    seed_salary_months!(employee, project, [{~D[2026-02-01], 10}])

    Ash.Seed.update!(
      Firmowid.Repo.get!(Member, employee.member.id),
      %{archived_at: ~D[2026-03-10]}
    )

    february = fn ->
      ~D[2026-02-01]
      |> Finances.list_monthly_salaries!(scope: scope)
      |> Enum.map(&{&1.member_id, &1.expected_amount})
    end

    assert february.() == [{employee.member.id, Money.new!(:PLN, 1000)}]

    capture_log(fn ->
      assert :ok = Core.destroy_user(employee, actor: with_session_claims(employee))
    end)

    assert february.() == [{employee.member.id, Money.new!(:PLN, 1000)}]
  end

  test "prioritizes the payroll month and shows all candidates up to six months back", %{
    conn: conn
  } do
    admin = admin_fixture()

    project =
      Ash.Seed.seed!(Project, %{
        name: "Salary matching",
        organization_id: admin.member.organization_id
      })

    month_hours =
      for offset <- -7..1 do
        month = Date.shift(~D[2026-01-01], month: offset)
        {month, if(month == ~D[2025-12-01], do: 9, else: 10)}
      end

    seed_salary_months!(admin, project, month_hours)

    conn = log_in_user(conn, admin)

    for {date, expected_month} <- [
          {~D[2026-01-14], ~D[2025-12-01]},
          {~D[2026-01-15], ~D[2026-01-01]}
        ] do
      transaction =
        transaction_fixture!(admin, %{booking_date: date, amount: Money.new!(:PLN, -1000)})

      {:ok, view, html} = live(conn, ~p"/transakcje/#{transaction.id}")

      candidate_ids = salary_candidate_ids(html)

      assert length(candidate_ids) == 7
      assert hd(candidate_ids) == "salary-suggestion-#{admin.member.id}-#{expected_month}"
      assert has_element?(view, "#salary-suggestion-#{admin.member.id}-2025-07-01")
      refute has_element?(view, "#salary-suggestion-#{admin.member.id}-2025-06-01")
      refute has_element?(view, "#salary-suggestion-#{admin.member.id}-2026-02-01")

      view
      |> element("#salary-suggestion-#{admin.member.id}-#{expected_month} button", "Potwierdź")
      |> render_click()

      assert has_element?(view, "#salary-confirmation")
      refute has_element?(view, "#salary-suggestions")

      view |> element("#disconnect-salary") |> render_click()
      assert has_element?(view, "#salary-suggestions")
    end
  end

  test "full recipient name outranks month and amount without excluding unnamed candidates", %{
    conn: conn
  } do
    admin = admin_fixture(%{name: "Łukasz Żółć"})

    project =
      Ash.Seed.seed!(Project, %{
        name: "Salary names",
        organization_id: admin.member.organization_id
      })

    [partial, unrelated, unnamed] =
      for name <- ["Adam Żółć", "Adam Nowak", nil] do
        employee = user_in_org_fixture(admin.member.organization_id, %{name: name})

        seed_salary_months!(employee, project, [{~D[2025-12-01], 10}])
        employee
      end

    seed_salary_months!(admin, project, [{~D[2025-12-01], 1}, {~D[2025-10-01], 10}])
    conn = log_in_user(conn, admin)

    for recipient <- ["ZOLC LUKASZ", "  ŁUKASZ, ŻÓŁĆ  ul. Testowa 12 "] do
      transaction =
        transaction_fixture!(admin, %{creditor_name: recipient, amount: Money.new!(:PLN, -1000)})

      {:ok, view, html} = live(conn, ~p"/transakcje/#{transaction.id}")

      ids = salary_candidate_ids(html)

      assert Enum.take(ids, 3) == [
               "salary-suggestion-#{admin.member.id}-2025-12-01",
               "salary-suggestion-#{admin.member.id}-2025-10-01",
               "salary-suggestion-#{partial.member.id}-2025-12-01"
             ]

      assert MapSet.new(Enum.drop(ids, 3)) ==
               MapSet.new([
                 "salary-suggestion-#{unrelated.member.id}-2025-12-01",
                 "salary-suggestion-#{unnamed.member.id}-2025-12-01"
               ])

      assert has_element?(
               view,
               "#salary-suggestion-#{unnamed.member.id}-2025-12-01",
               to_string(unnamed.email)
             )
    end

    for recipient <- ["Żółć", nil] do
      transaction =
        transaction_fixture!(admin, %{creditor_name: recipient, amount: Money.new!(:PLN, -1000)})

      {:ok, _view, html} = live(conn, ~p"/transakcje/#{transaction.id}")
      ids = salary_candidate_ids(html)

      assert length(ids) == 5
      assert hd(ids) != "salary-suggestion-#{admin.member.id}-2025-12-01"
      assert "salary-suggestion-#{admin.member.id}-2025-10-01" in ids
    end
  end

  test "accepts a difference of 1000 PLN but rejects amounts beyond the window" do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    project = Ash.Seed.seed!(Project, %{name: "Payout tolerance", organization_id: scope.tenant})
    seed_salary_months!(admin, project, [{~D[2025-12-01], 10}])

    boundary = transaction_fixture!(admin, %{amount: Money.new!(:PLN, -2000)})
    outside = transaction_fixture!(admin, %{amount: Money.new!(:PLN, "-2000.01")})

    assert %{suggestions: [%{difference: difference}]} =
             Finances.suggest_transaction_salaries!(boundary.id, scope: scope)

    assert Money.equal?(difference, Money.new!(:PLN, 1000))

    assert %{suggestions: [], reason: :amount_out_of_range} =
             Finances.suggest_transaction_salaries!(outside.id, scope: scope)
  end

  test "shows zero state for an unmatched transaction", %{conn: conn} do
    admin = admin_fixture()

    transaction =
      transaction_fixture!(admin, %{remittance_information_unstructured: "Unmatched payment"})

    conn = log_in_user(conn, admin)

    {:ok, view, html} = live(conn, ~p"/transakcje/#{transaction.id}")

    assert has_element?(view, "#transaction-show", "Brak propozycji")

    assert has_element?(
             view,
             "#transaction-show",
             "Firmowid nie znalazł jeszcze faktur, które mogłyby pasować do tej transakcji."
           )

    assert has_element?(view, "#transaction-show button[phx-click='toggle-invoicing']", "Pomiń")

    refute html =~ "Dopasowanie"
    refute html =~ "Transakcja pominięta"
  end

  test "shows skipped state for a skipped transaction", %{conn: conn} do
    admin = admin_fixture()
    transaction = transaction_fixture!(admin, %{skip_invoicing: true})
    conn = log_in_user(conn, admin)

    {:ok, view, html} = live(conn, ~p"/transakcje/#{transaction.id}")

    assert has_element?(view, "#transaction-show", "Transakcja pominięta")

    assert has_element?(
             view,
             "#transaction-show",
             "Firmowid nie szuka dokumentu dla tej transakcji."
           )

    assert has_element?(view, "#transaction-show button[phx-click='toggle-invoicing']")

    refute html =~ "Brak propozycji"
    refute html =~ "Dopasowanie"
  end

  test "shows connected view when the transaction is linked to an invoice", %{conn: conn} do
    admin = admin_fixture()

    transaction =
      transaction_fixture!(admin, %{
        remittance_information_unstructured: "Supplier payment January"
      })

    invoice = cost_invoice_fixture!(admin)
    link_transaction_to_cost_invoice!(admin, transaction, invoice)
    conn = log_in_user(conn, admin)

    {:ok, view, html} = live(conn, ~p"/transakcje/#{transaction.id}")

    assert has_element?(view, "#transaction-show", "Dopasowana faktura")
    assert has_element?(view, "#transaction-show", "Komplet")
    assert has_element?(view, "#transaction-show", invoice.invoice_identifier)
    assert has_element?(view, "#transaction-show", invoice.seller_display_name)
    assert has_element?(view, "#transaction-show", "Faktura kosztowa")
    assert has_element?(view, "#transaction-show button[phx-click='unlink_all']")

    refute html =~ "Brak propozycji"
    refute html =~ "Transakcja pominięta"
  end

  test "suggests tenant-owned cost invoices and confirms and undoes a match from the transaction",
       %{conn: conn} do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    transaction = transaction_fixture!(admin, %{})
    invoice = cost_invoice_fixture!(admin)
    skipped = cost_invoice_fixture!(admin, %{skip_invoicing: true})
    foreign = cost_invoice_fixture!(admin_fixture())
    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/transakcje/#{transaction.id}")

    assert has_element?(view, "#invoice-suggestions", invoice.invoice_identifier)
    refute has_element?(view, "#invoice-suggestion-#{skipped.id}")
    refute has_element?(view, "#invoice-suggestion-#{foreign.id}")
    refute has_element?(view, "#transaction-show", "Brak propozycji")
    assert has_element?(view, "#invoice-suggestion-#{invoice.id} button[data-variant=primary]")

    # A transfer above the invoice may pay another one too.
    above =
      transaction_fixture!(admin, %{
        amount: Money.new!("PLN", "-111.00"),
        booking_date: invoice.due_date,
        remittance_information_unstructured: invoice.invoice_identifier
      })

    {:ok, above_view, _html} = live(conn, ~p"/transakcje/#{above.id}")

    assert has_element?(
             above_view,
             "#invoice-suggestion-#{invoice.id} button[data-variant=outline]"
           )

    view
    |> element("#invoice-suggestion-#{invoice.id} button", "Dopasuj")
    |> render_click()

    assert has_element?(view, "#transaction-show", "Komplet")
    refute has_element?(view, "#invoice-suggestions")

    assert %{transactions: [%{id: transaction_id}]} =
             Invoicing.get_cost_invoice!(invoice.id, load: [:transactions], scope: scope)

    assert transaction_id == transaction.id

    view |> element("button[phx-click='unlink_all']") |> render_click()

    assert has_element?(view, "#invoice-suggestions", invoice.invoice_identifier)
  end

  test "tells a payment for a sale from a seller's refund and shows the linked refund as one", %{
    conn: conn
  } do
    admin = admin_fixture()

    transaction =
      transaction_fixture!(admin, %{
        amount: Money.new!(:PLN, 123),
        debtor_name: "Example customer"
      })

    sale = sales_invoice_fixture!(admin)

    invoice = paid_and_corrected_invoice!(admin, "KSEF-REFUNDED", 123)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/transakcje/#{transaction.id}")
    refund = "#invoice-suggestion-#{invoice.id}"
    text = &Gettext.gettext(Firmowid.Gettext, &1)
    overdue = Gettext.pgettext(Firmowid.Gettext, "transaction page", "overdue")

    assert has_element?(view, refund, text.("Seller's refund"))
    refute has_element?(view, refund, overdue)

    sale = "#invoice-suggestion-#{sale.id}"
    assert has_element?(view, sale, text.("Payment for a sale"))
    assert has_element?(view, sale, overdue)

    view |> element("#{refund} button", "Dopasuj") |> render_click()
    linked = "#matched-invoice-#{invoice.id}"
    assert has_element?(view, linked, text.("Seller's refund"))
    assert has_element?(view, linked, to_string(transaction.amount))
  end

  test "shows what each of several invoices refunded by one transfer gives back", %{conn: conn} do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    first = paid_and_corrected_invoice!(admin, "KSEF-FIRST", 123)
    second = paid_and_corrected_invoice!(admin, "KSEF-SECOND", 77)
    transaction = transaction_fixture!(admin, %{amount: Money.new!(:PLN, 200)})

    for invoice <- [first, second],
        do: Invoicing.connect_cost_invoice_transactions!(invoice, [transaction.id], scope: scope)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/transakcje/#{transaction.id}")

    for {invoice, amount} <- [{first, 123}, {second, 77}],
        do:
          assert(
            has_element?(
              view,
              "#matched-invoice-#{invoice.id}",
              to_string(Money.new!(:PLN, amount))
            )
          )
  end

  test "suggests confirmed sales invoices for an incoming transaction and confirms the match", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    transaction =
      transaction_fixture!(admin, %{
        amount: Money.new!(:PLN, 123),
        debtor_name: "Example customer"
      })

    invoice = sales_invoice_fixture!(admin)
    draft = sales_invoice_fixture!(admin, %{invoice_number: nil})
    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/transakcje/#{transaction.id}")

    assert has_element?(view, "#invoice-suggestions", invoice.invoice_number)
    refute has_element?(view, "#invoice-suggestion-#{draft.id}")

    view
    |> element("#invoice-suggestion-#{invoice.id} button", "Dopasuj")
    |> render_click()

    assert has_element?(view, "#transaction-show", "Komplet")
    assert has_element?(view, "#transaction-show", "Faktura sprzedażowa")

    assert %{transactions: [%{id: transaction_id}]} =
             Invoicing.get_sales_invoice!(invoice.id, load: [:transactions], scope: scope)

    assert transaction_id == transaction.id
  end

  test "preserves transaction return context in linked invoice navigation", %{conn: conn} do
    admin = admin_fixture()

    transaction =
      transaction_fixture!(admin, %{remittance_information_unstructured: "Linked return flow"})

    invoice = cost_invoice_fixture!(admin)
    link_transaction_to_cost_invoice!(admin, transaction, invoice)
    conn = log_in_user(conn, admin)

    raw_origin_return_to = "/fakturowanie?miesiac=2026-01-15&filtr=faktury"
    origin_return_to = Navigation.return_to_path(raw_origin_return_to)
    transaction_return_to = Navigation.transaction_show_path(transaction, origin_return_to)
    expected_invoice_path = Navigation.cost_invoice_show_path(invoice, transaction_return_to)

    {:ok, _view, html} =
      live(conn, ~p"/transakcje/#{transaction.id}?#{[powrot_do: raw_origin_return_to]}")

    assert html =~ ~s(href="#{expected_invoice_path}")
  end

  test "ignores a non-allowlisted return_to path", %{conn: conn} do
    admin = admin_fixture()
    transaction = transaction_fixture!(admin, %{booking_date: ~D[2026-01-10]})
    conn = log_in_user(conn, admin)

    {:ok, _view, html} =
      live(conn, ~p"/transakcje/#{transaction.id}?#{[powrot_do: "https://example.com"]}")

    refute html =~ "https://example.com"
  end

  test "shows the expected payment a transaction fulfils, completed without an undo", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    transaction = transaction_fixture!(admin, %{amount: Money.new!(:PLN, "-1773.96")})

    expected =
      Finances.create_expected_transaction!(
        %{
          date: ~D[2026-01-20],
          amount: Money.new!(:PLN, "-1773.96"),
          description: "Social security for December"
        },
        scope: scope,
        private_arguments: %{forecast_key: "zus:2025-12:acme"}
      )

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/transakcje/#{transaction.id}")
    refute has_element?(view, "#transaction-matching[data-state=expected]")

    # The assistant fulfils the expectation while the page is open.
    Finances.connect_expected_transaction_transactions!(expected, [transaction.id], scope: scope)

    panel = "#transaction-matching[data-state=expected]"
    assert has_element?(view, panel, "Oczekiwana płatność · Social security for December")
    assert has_element?(view, panel, "Prognoza podatków")
    assert has_element?(view, panel, "Dopasowano ręcznie")
    assert has_element?(view, panel, "Komplet")
    refute has_element?(view, "#transaction-matching [phx-click=unlink_all]")
  end

  test "offers an upload only when a matched transfer can still take an invoice", %{conn: conn} do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    conn = log_in_user(conn, admin)

    invoiced = transaction_fixture!(admin, %{})
    link_transaction_to_cost_invoice!(admin, invoiced, cost_invoice_fixture!(admin))
    {:ok, view, _html} = live(conn, ~p"/transakcje/#{invoiced.id}")

    assert has_element?(
             view,
             "#transaction-matching[data-state=matched] #transaction-invoice-upload"
           )

    assert has_element?(view, "#file-drop-overlay")

    expected =
      Finances.create_expected_transaction!(
        %{date: ~D[2026-01-20], amount: Money.new!(:PLN, -100), description: "Tax"},
        scope: scope
      )

    settled = transaction_fixture!(admin, %{})
    Finances.connect_expected_transaction_transactions!(expected, [settled.id], scope: scope)
    {:ok, view, _html} = live(conn, ~p"/transakcje/#{settled.id}")
    assert has_element?(view, "#transaction-matching[data-state=expected]")
    refute has_element?(view, "#transaction-invoice-upload")
    refute has_element?(view, "#file-drop-overlay")
  end

  test "shows the invoice an expected income was paid on issue with, next to its expectation", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    invoice = sales_invoice_fixture!(admin)
    transaction = transaction_fixture!(admin, %{amount: Money.new!(:PLN, 2460)})

    expected =
      Finances.create_expected_transaction!(
        %{
          date: ~D[2026-01-22],
          amount: Money.new!(:PLN, 2460),
          description: invoice.invoice_number,
          sales_invoice_ids: [invoice.id]
        },
        scope: scope
      )

    Finances.connect_expected_transaction_transactions!(expected, [transaction.id], scope: scope)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/transakcje/#{transaction.id}")

    panel = "#transaction-matching[data-state=expected]"
    assert has_element?(view, panel, "Oczekiwana wpłata · #{invoice.invoice_number}")
    assert has_element?(view, panel, "Faktura zapłacona przy wystawieniu")
    assert has_element?(view, "#{panel} [id$='#{invoice.id}']", "Faktura sprzedażowa")
  end

  test "tells how each linked invoice came to be linked: automatically with a score, manually, or not at all",
       %{conn: conn} do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    # Enough for all three: a transfer pays no costs above its own amount.
    transaction = transaction_fixture!(admin, %{amount: Money.new!("PLN", "-9000.00")})
    automatic = cost_invoice_fixture!(admin)
    manual = cost_invoice_fixture!(admin)
    unrecorded = cost_invoice_fixture!(admin)

    {:ok, _invoices} =
      Invoicing.connect_transaction_to_invoices(transaction.id, [{:cost, automatic.id}], scope, %{
        confidence_score: 0.98,
        source: :auto_match
      })

    Invoicing.connect_cost_invoice_transactions!(manual, [transaction.id], scope: scope)
    link_transaction_to_cost_invoice!(admin, transaction, unrecorded)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/transakcje/#{transaction.id}")

    card = &"#matched-invoice-#{&1.id}"
    assert has_element?(view, card.(automatic), "98%")
    assert has_element?(view, card.(automatic), "dopasowano automatycznie")
    assert has_element?(view, card.(manual), "Dopasowano ręcznie")
    refute has_element?(view, card.(manual), "%")
    refute has_element?(view, card.(unrecorded), "Dopasowano")
    refute has_element?(view, card.(unrecorded), "dopasowano")
  end

  test "locks the upload only while files sent from this transaction's page are being read", %{
    conn: conn
  } do
    admin = admin_fixture()
    org_id = admin.member.organization_id
    transaction = transaction_fixture!(admin, %{})
    other = transaction_fixture!(admin, %{})

    Ash.Seed.seed!(Blob, %{
      organization_id: org_id,
      blob_path: "#{org_id}/lock-test.pdf",
      blob_checksum: "lock-test",
      original_filename: "lock-test.pdf",
      processing_target: :cost_invoice,
      processing_state: :pending,
      processing_metadata: %{"transaction_id" => transaction.id}
    })

    conn = log_in_user(conn, admin)

    {:ok, locked, _html} = live(conn, ~p"/transakcje/#{transaction.id}")
    assert has_element?(locked, "#transaction-upload-status", "Wgrywanie dokumentu…")
    assert has_element?(locked, "#transaction-invoice-upload-disabled", "Wgraj fakturę")
    refute has_element?(locked, "#transaction-invoice-upload label")

    {:ok, free, _html} = live(conn, ~p"/transakcje/#{other.id}")
    refute has_element?(free, "#transaction-upload-status")
    refute has_element?(free, "#transaction-invoice-upload-disabled")
    assert has_element?(free, "#transaction-invoice-upload label", "Wgraj fakturę")
  end

  test "a member who may not upload still opens the page", %{conn: conn} do
    admin = admin_fixture()
    transaction = transaction_fixture!(admin, %{})
    invoicing = user_in_org_fixture(admin.member.organization_id, %{role: :invoicing})

    {:ok, view, _html} = conn |> log_in_user(invoicing) |> live(~p"/transakcje/#{transaction.id}")

    assert has_element?(view, "#transaction-matching")
    refute has_element?(view, "#transaction-invoice-upload")
  end

  test "matches a cost invoice chosen in the search window", %{conn: conn} do
    admin = admin_fixture()
    transaction = transaction_fixture!(admin, %{amount: Money.new!("PLN", "-250.00")})
    first_part = transaction_fixture!(admin, %{amount: Money.new!("PLN", "-150.00")})
    seller = %{seller: "Acme Hosting", seller_display_name: "Acme Hosting"}

    unmatched = cost_invoice_fixture!(admin, seller)

    paid_in_part =
      cost_invoice_fixture!(admin, Map.put(seller, :amount, Money.new!("PLN", "-400.00")))

    overpaid =
      cost_invoice_fixture!(
        admin,
        Map.merge(seller, %{
          ksef_number: "KSEF-OVERPAID",
          invoice_type: :vat,
          amount: Money.new!("PLN", "30.00")
        })
      )

    paid = cost_invoice_fixture!(admin, Map.put(seller, :amount, Money.new!("PLN", "-90.00")))
    payment = transaction_fixture!(admin, %{amount: Money.new!("PLN", "-90.00")})
    foreign = cost_invoice_fixture!(admin_fixture(), seller)
    scope = Scope.new!(admin, admin.member.organization_id)
    Invoicing.connect_cost_invoice_transactions!(paid_in_part, [first_part.id], scope: scope)
    Invoicing.connect_cost_invoice_transactions!(paid, [payment.id], scope: scope)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/transakcje/#{transaction.id}")
    assert has_element?(view, "#invoice-suggestion-#{paid_in_part.id}", "250,00")
    assert has_element?(view, "#find-invoice")

    # The browser opens the window and tells the server.
    search = find_live_child(view, "search-#{admin.member.organization_id}")

    search
    |> element("#app-search")
    |> render_hook("open", %{"kinds" => [], "phrase" => "", "transaction_id" => transaction.id})

    # Until the invoices are read, the filter shows no numbers. Zeros would say there are none.
    search |> element("#app-search-form") |> render_change(%{"szukaj" => "acme"})
    refute has_element?(search, "#app-search-matching button", ~r/\b0\b/)

    render_async(search)
    assert has_element?(search, "#app-search-transaction", "Supplier Sp. z o.o.")
    assert has_element?(search, "#app-search-option-#{unmatched.id}", "Acme Hosting")
    assert has_element?(search, "#app-search-option-#{paid_in_part.id}")
    refute has_element?(search, "#app-search-option-#{paid.id}")
    assert has_element?(search, "#app-search-matching button", ~r/Niedopasowane\s+2/)
    assert has_element?(search, "#app-search-matching button", ~r/Wszystkie\s+3/)

    search |> element("#app-search-matching button", "Wszystkie") |> render_click()
    assert has_element?(search, "#app-search-option-#{paid.id}", "Dopasowana")
    refute has_element?(search, "#app-search-option-#{foreign.id}")
    refute has_element?(search, "#app-search-option-#{overpaid.id}")

    # The window sends the chosen invoice to this page. One of another company links nothing, and
    # neither does any for a skipped transfer.
    render_click(view, "connect_invoice", %{"invoice_id" => foreign.id})
    assert has_element?(view, "#transaction-matching[data-state=open]")

    render_click(view, "toggle-invoicing")
    refute has_element?(view, "#find-invoice")
    render_click(view, "connect_invoice", %{"invoice_id" => unmatched.id})
    assert has_element?(view, "#transaction-matching[data-state=skipped]")
    render_click(view, "toggle-invoicing")

    render_click(view, "connect_invoice", %{"invoice_id" => paid_in_part.id})
    assert has_element?(view, "#transaction-matching[data-state=matched]")
    assert has_element?(view, "#matched-invoice-#{paid_in_part.id}")

    assert Enum.sort(Enum.map(Ash.load!(paid_in_part, :transactions, scope: scope).transactions, & &1.id)) ==
             Enum.sort([first_part.id, transaction.id])
  end

  test "matches a sales invoice chosen in the search window, also one paid in part", %{conn: conn} do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    # Far from the amount and the date of every invoice, so none is proposed.
    transaction =
      transaction_fixture!(admin, %{
        amount: Money.new!(:PLN, "50.00"),
        booking_date: ~D[2026-11-20],
        value_date: ~D[2026-11-20]
      })

    first_part = transaction_fixture!(admin, %{amount: Money.new!(:PLN, "73.00")})
    payment = transaction_fixture!(admin, %{amount: Money.new!(:PLN, "123.00")})

    unmatched = sales_invoice_fixture!(admin)
    paid_in_part = sales_invoice_fixture!(admin, %{buyer_full_name: "Acme Sp. z o.o."})
    paid = sales_invoice_fixture!(admin)
    draft = sales_invoice_fixture!(admin, %{invoice_number: nil})
    paid_on_issue = sales_invoice_fixture!(admin, %{paid_on: ~D[2026-01-10]})
    foreign = sales_invoice_fixture!(admin_fixture())
    Invoicing.connect_sales_invoice_transactions!(paid_in_part, [first_part.id], scope: scope)
    Invoicing.connect_sales_invoice_transactions!(paid, [payment.id], scope: scope)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/transakcje/#{transaction.id}")
    assert has_element?(view, "#no-proposals")
    assert has_element?(view, "#find-invoice")

    search = find_live_child(view, "search-#{admin.member.organization_id}")

    search
    |> element("#app-search")
    |> render_hook("open", %{"kinds" => [], "phrase" => "", "transaction_id" => transaction.id})

    render_async(search)
    assert has_element?(search, "#app-search-matching button", ~r/Niedopasowane\s+2/)
    assert has_element?(search, "#app-search-matching button", ~r/Wszystkie\s+3/)

    search |> element("#app-search-matching button", "Wszystkie") |> render_click()
    assert has_element?(search, "#app-search-option-#{paid.id}", "Dopasowana")

    for hidden <- [draft, paid_on_issue, foreign],
        do: refute(has_element?(search, "#app-search-option-#{hidden.id}"))

    search
    |> element("#app-search-form")
    |> render_change(%{"szukaj" => unmatched.invoice_number})

    assert has_element?(search, "#app-search-option-#{unmatched.id}")
    refute has_element?(search, "#app-search-option-#{paid_in_part.id}")

    search |> element("#app-search-form") |> render_change(%{"szukaj" => "acme"})
    assert has_element?(search, "#app-search-option-#{paid_in_part.id}")
    refute has_element?(search, "#app-search-option-#{unmatched.id}")

    for refused <- [draft, foreign] do
      render_click(view, "connect_invoice", %{"invoice_id" => refused.id})
      assert has_element?(view, "#transaction-matching[data-state=open]")
    end

    render_click(view, "connect_invoice", %{"invoice_id" => paid_in_part.id})
    assert has_element?(view, "#transaction-matching[data-state=matched]")

    linked =
      Ash.load!(paid_in_part, [:outstanding_amount, :transactions_join_assoc], scope: scope)

    assert Money.zero?(linked.outstanding_amount)

    assert [%{amount: part}] =
             Enum.filter(linked.transactions_join_assoc, &(&1.transaction_id == transaction.id))

    assert Money.equal?(part, Money.new!(:PLN, "50.00"))
  end

  test "offers no search for an invoice to a member who may not match", %{conn: conn} do
    admin = admin_fixture()
    invoicing = user_in_org_fixture(admin.member.organization_id, %{role: :invoicing})
    conn = log_in_user(conn, invoicing)

    for amount <- ["50.00", "-50.00"] do
      transaction = transaction_fixture!(admin, %{amount: Money.new!(:PLN, amount)})
      {:ok, view, _html} = live(conn, ~p"/transakcje/#{transaction.id}")
      assert has_element?(view, "#transaction-matching[data-state=open]")
      refute has_element?(view, "#find-invoice")
    end
  end

  test "offers to undo an unlinking only when the invoice would not come back as a proposal", %{
    conn: conn
  } do
    admin = admin_fixture()
    conn = log_in_user(conn, admin)

    # A payment far from the invoice's amount is never proposed again, so the unlinking is offered back.
    outside = transaction_fixture!(admin, %{amount: Money.new!("PLN", "-250.00")})
    far_invoice = cost_invoice_fixture!(admin)
    link_transaction_to_cost_invoice!(admin, outside, far_invoice)

    {:ok, view, _html} = live(conn, ~p"/transakcje/#{outside.id}")
    view |> element("[phx-click=unlink_all]") |> render_click()

    assert has_element?(view, "#transaction-matching[data-state=open]")
    refute has_element?(view, "#invoice-suggestion-#{far_invoice.id}")
    assert has_element?(view, "[data-part=action]", "Cofnij")
    assert render(view) =~ "Faktura odłączona. Jeśli chcesz, możesz to jeszcze cofnąć."

    view |> element("[data-part=action]") |> render_click()

    assert has_element?(view, "#transaction-matching[data-state=matched]")
    assert has_element?(view, "#matched-invoice-#{far_invoice.id}")

    # A pair the proposals bring back needs no undo.
    inside = transaction_fixture!(admin, %{})
    near_invoice = cost_invoice_fixture!(admin)
    link_transaction_to_cost_invoice!(admin, inside, near_invoice)

    {:ok, view, _html} = live(conn, ~p"/transakcje/#{inside.id}")
    view |> element("[phx-click=unlink_all]") |> render_click()

    assert has_element?(view, "#invoice-suggestion-#{near_invoice.id}")
    refute has_element?(view, "[data-part=action]", "Cofnij")
  end

  defp salary_candidate_ids(html) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#salary-suggestions [id^='salary-suggestion-']")
    |> LazyHTML.attribute("id")
  end

  defp seed_salary_contract!(user, type, starts_at) do
    unique = System.unique_integer([:positive])

    blob =
      Ash.Seed.seed!(Blob, %{
        organization_id: user.member.organization_id,
        blob_path: "salary-contract-#{unique}.pdf",
        blob_checksum: "salary-contract-#{unique}",
        original_filename: "contract.pdf"
      })

    Ash.Seed.seed!(UserEmploymentContract, %{
      organization_id: user.member.organization_id,
      member_id: user.member.id,
      blob_id: blob.id,
      starts_at: starts_at,
      contract_type: type,
      salary: Money.new!(:PLN, 100),
      status: :active
    })
  end

  defp seed_salary_months!(user, project, month_hours, submit_hours? \\ true) do
    Ash.Seed.seed!(UserSalary, %{
      member_id: user.member.id,
      organization_id: user.member.organization_id,
      hourly_rate: Decimal.new(100),
      starts_at: ~U[2025-01-01 00:00:00Z]
    })

    Enum.each(month_hours, fn {month, hours} ->
      start = DateTime.new!(month, ~T[08:00:00], "Etc/UTC")

      Ash.Seed.seed!(Session, %{
        member_id: user.member.id,
        organization_id: user.member.organization_id,
        project_id: project.id,
        title: "Salary matching hours",
        start_datetime: start,
        end_datetime: DateTime.shift(start, hour: hours)
      })

      if submit_hours?, do: seed_hours_record!(user, month, hours, :submitted)
    end)
  end

  defp seed_hours_record!(user, month, hours, status) do
    unique = System.unique_integer([:positive])

    blob =
      Ash.Seed.seed!(Blob, %{
        organization_id: user.member.organization_id,
        blob_path: "salary-hours-#{unique}.pdf",
        blob_checksum: "salary-hours-#{unique}",
        original_filename: "hours.pdf"
      })

    Ash.Seed.seed!(HoursRecord, %{
      organization_id: user.member.organization_id,
      member_id: user.member.id,
      blob_id: blob.id,
      month: month.month,
      year: month.year,
      number_of_hours: hours,
      submission_status: status
    })
  end

  defp delegation_fixture!(member, attrs) do
    delegation =
      Ash.Seed.seed!(
        Delegation,
        Map.merge(
          %{
            organization_id: member.organization_id,
            member_id: member.id,
            title: "Wyjazd do klienta",
            billing_month: ~D[2026-01-01],
            command_date: ~D[2026-01-05],
            destination: "Kraków",
            transport_types: [:railway],
            purpose: "Spotkanie z klientem",
            expected_cost: Money.new(:PLN, 500),
            start_date: ~D[2026-01-12],
            end_date: ~D[2026-01-13],
            reference: "TRIP-#{System.unique_integer([:positive])}"
          },
          attrs
        )
      )

    Ash.Seed.seed!(DelegationExpense, %{
      delegation_id: delegation.id,
      organization_id: member.organization_id,
      kind: :other,
      original_filename: "bilet.pdf",
      document_number: "BILET/1",
      expense_amount: Money.new(:PLN, 420),
      details: %{type: "other", description: "Bilety"}
    })

    delegation
  end

  defp transaction_fixture!(admin, attrs) do
    unique = System.unique_integer([:positive])

    defaults = %{
      transaction_id: "TX-SHOW-#{unique}",
      internal_transaction_id: "INT-TX-SHOW-#{unique}",
      creditor_name: "Supplier Sp. z o.o.",
      creditor_account: "PL02114020040000300201355387",
      debtor_name: "Firmowid Sp. z o.o.",
      debtor_account: "PL61109010140000071219812874",
      amount: Money.new!("PLN", Decimal.new("-100.00")),
      booking_date: ~D[2026-01-10],
      value_date: ~D[2026-01-10],
      remittance_information_unstructured: "Payment January",
      bank_account_id: bank_account_fixture!(admin).id,
      skip_invoicing: false,
      organization_id: admin.member.organization_id
    }

    Ash.Seed.seed!(Transaction, Map.merge(defaults, attrs))
  end

  defp cost_invoice_fixture!(admin, attrs \\ %{}) do
    defaults = %{
      seller: "Supplier Sp. z o.o.",
      seller_display_name: "Supplier Sp. z o.o.",
      invoice_identifier: "CI/SHOW/#{System.unique_integer([:positive])}",
      description: "Cost invoice show test",
      sale_date: ~D[2026-01-10],
      issue_date: ~D[2026-01-10],
      due_date: ~D[2026-01-24],
      amount: Money.new!("PLN", Decimal.new("-100.00")),
      skip_invoicing: false,
      organization_id: admin.member.organization_id
    }

    Ash.Seed.seed!(CostInvoice, Map.merge(defaults, attrs))
  end

  # Paid with 1000, then lowered by `refund`, which the seller now owes.
  defp paid_and_corrected_invoice!(admin, ksef_number, refund) do
    attrs = %{
      ksef_number: ksef_number,
      seller: "Example customer",
      seller_display_name: "Example customer",
      amount: Money.new!(:PLN, -1000)
    }

    invoice = cost_invoice_fixture!(admin, attrs)
    payment = transaction_fixture!(admin, %{amount: Money.new!(:PLN, -1000)})
    link_transaction_to_cost_invoice!(admin, payment, invoice)

    cost_invoice_fixture!(
      admin,
      Map.merge(attrs, %{
        ksef_number: nil,
        original_invoice_ksef_number: ksef_number,
        invoice_type: :kor,
        invoice_identifier: "KOR/#{ksef_number}",
        due_date: nil,
        amount: Money.new!(:PLN, refund)
      })
    )

    invoice
  end

  defp sales_invoice_fixture!(admin, attrs \\ %{}) do
    invoice =
      Ash.Seed.seed!(
        SalesInvoice,
        Map.merge(
          %{
            invoice_number: "SI/SHOW/#{System.unique_integer([:positive])}",
            issue_date: ~D[2026-01-10],
            sale_date: ~D[2026-01-10],
            due_date: ~D[2026-01-24],
            currency: "PLN",
            buyer_full_name: "Example customer",
            seller_account_number: "PL61109010140000071219812874",
            organization_id: admin.member.organization_id
          },
          attrs
        )
      )

    Ash.Seed.seed!(SalesInvoiceItem, %{
      sales_invoice_id: invoice.id,
      organization_id: admin.member.organization_id,
      index: 0,
      name: "Programming service",
      quantity: Decimal.new(1),
      unit: "szt.",
      unit_price: Decimal.new(100),
      vat_rate: "23"
    })

    invoice
  end

  defp link_transaction_to_cost_invoice!(admin, transaction, invoice) do
    Ash.Seed.seed!(CostInvoiceTransaction, %{
      cost_invoice_id: invoice.id,
      transaction_id: transaction.id,
      organization_id: admin.member.organization_id
    })
  end
end
