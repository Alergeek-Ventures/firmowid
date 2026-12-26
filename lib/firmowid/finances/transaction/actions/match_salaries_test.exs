defmodule Firmowid.Finances.Transaction.Actions.MatchSalariesTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Blobs.Blob
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Workers.MatchingWorker
  alias Firmowid.Payroll.UserEmploymentContract
  alias Firmowid.Payroll.UserSalary
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Timetracker.HoursRecord
  alias Firmowid.Timetracker.Project
  alias Firmowid.Timetracker.Session

  @account "PL61 1090 1014 0000 0712 1981 2874"
  @december ~D[2026-12-01]
  @november ~D[2026-11-01]

  setup do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    employee = user_in_org_fixture(scope.tenant, %{role: :employee, name: "Jan Kowalski"})

    seed!(
      UserSalary,
      %{member_id: employee.member.id, hourly_rate: 100, starts_at: ~U[2025-01-01 00:00:00Z]},
      scope
    )

    %{admin: admin, scope: scope, member: store_account!(employee.member, @account)}
  end

  test "links a certain salary, says so, and never repeats a link a person undid",
       %{admin: admin, scope: scope} = context do
    work!(context, @december, 10)
    transfer = transfer!(admin)

    assert match(scope) == %{transfer.id => @december}
    assert [%{linked_automatically?: true}] = paid_salaries(scope)

    transfer.id
    |> Finances.get_transaction!(scope: scope)
    |> Finances.disconnect_transaction_salary!(%{}, scope: scope)

    assert match(scope) == %{}

    transfer.id
    |> Finances.get_transaction!(scope: scope)
    |> Finances.connect_transaction_salary!(
      %{salary_member_id: context.member.id, salary_month: @december},
      scope: scope
    )

    assert [%{linked_automatically?: false}] = paid_salaries(scope)
  end

  test "leaves every doubtful transfer to a person", %{admin: admin, scope: scope} = context do
    work!(context, @december, 10)

    titles = [
      "Wynagrodzenie 11/2026",
      "Wynagrodzenie XI/2026",
      "Wynagrodzenie 12/2026 cz. 2",
      "Zaległe wynagrodzenie",
      "Zaliczka na delegację",
      "Premia za grudzień",
      "Rach. 12/2026"
    ]

    doubtful =
      [
        %{amount: Money.new!(:PLN, "-1000.01")},
        %{creditor_account: "PL27 1140 2004 0000 3002 0135 5387"},
        %{creditor_account: nil},
        %{skip_invoicing: true},
        %{booking_date: ~D[2027-02-10], remittance_information_unstructured: "Przelew"}
      ] ++ Enum.map(titles, &%{remittance_information_unstructured: &1})

    # One at a time, as two transfers that may pay the same salary keep each other from it.
    for attributes <- doubtful do
      transfer = transfer!(admin, attributes)
      assert match(scope) == %{}, "linked #{inspect(attributes)}"
      Ash.Seed.update!(transfer, %{skip_invoicing: true})
    end
  end

  test "does not choose between two transfers for one salary",
       %{admin: admin, scope: scope} = context do
    work!(context, @december, 10)
    transfer!(admin)
    rival = transfer!(admin, %{booking_date: ~D[2026-12-30]})
    assert match(scope) == %{}

    Ash.Seed.update!(rival, %{remittance_information_unstructured: "Umowa zlecenie"})
    assert match(scope) == %{}
  end

  test "keeps the link a person made while the rule was running",
       %{admin: admin, scope: scope} = context do
    work!(context, @december, 10)
    salary = %{salary_member_id: context.member.id, salary_month: @december}
    linked = Finances.connect_transaction_salary!(transfer!(admin), salary, scope: scope)

    assert {:error, _stale} =
             Finances.connect_transaction_salary(linked, salary,
               scope: matcher_scope(scope),
               context: %{ash_events_metadata: %{source: :auto_match}}
             )

    assert [%{linked_automatically?: false}] = paid_salaries(scope)
  end

  test "does not read a name as a month", %{admin: admin, scope: scope} = context do
    may = ~D[2027-05-01]
    june = ~D[2027-06-01]
    work!(context, may, 10)
    work!(context, june, 10)

    transfer =
      transfer!(admin, %{
        booking_date: ~D[2027-07-09],
        creditor_name: "Maja Kowalska",
        remittance_information_unstructured: "Wynagrodzenie Maja Kowalska"
      })

    assert match(scope) == %{}

    Ash.Seed.update!(transfer, %{
      remittance_information_unstructured: "Maja Kowalska, wynagrodzenie za czerwiec"
    })

    assert match(scope) == %{transfer.id => june}
  end

  test "chooses between two equal unpaid months only when the title names one",
       %{admin: admin, scope: scope} = context do
    work!(context, @november, 10)
    work!(context, @december, 10)
    transfer = transfer!(admin, %{remittance_information_unstructured: "Wynagrodzenie"})

    assert match(scope) == %{}

    Ash.Seed.update!(transfer, %{remittance_information_unstructured: "Wynagrodzenie za listopad"})

    assert match(scope) == %{transfer.id => @november}
  end

  test "does not take a name of one word out of the title, as it may be the month",
       %{admin: admin, scope: scope} = context do
    Ash.Seed.update!(context.member, %{name: "Maja"})
    work!(context, ~D[2027-06-01], 10)

    transfer!(admin, %{
      booking_date: ~D[2027-07-09],
      creditor_name: "Maja",
      remittance_information_unstructured: "Wynagrodzenie maja"
    })

    assert match(scope) == %{}
  end

  test "sees a rival from the first month it could pay",
       %{admin: admin, scope: scope} = context do
    work!(context, ~D[2026-08-01], 10)
    august = %{remittance_information_unstructured: "Wynagrodzenie 08/2026"}
    transfer!(admin, Map.put(august, :booking_date, ~D[2026-08-10]))
    transfer!(admin, Map.put(august, :booking_date, ~D[2027-02-25]))

    transfer!(admin, %{booking_date: ~D[2027-08-20], remittance_information_unstructured: "Zakup"})

    assert match(scope) == %{}
  end

  test "waits until the hours are submitted", %{admin: admin, scope: scope} = context do
    work!(context, @december, 10, submitted?: false)
    transfer = transfer!(admin)
    assert match(scope) == %{}

    submit!(context, @december, 10)
    assert match(scope) == %{transfer.id => @december}
  end

  test "a month without submitted hours may be the one that was paid",
       %{admin: admin, scope: scope} = context do
    work!(context, @november, 10, submitted?: false)
    work!(context, @december, 10)
    transfer!(admin, %{remittance_information_unstructured: "Wynagrodzenie"})

    assert match(scope) == %{}
  end

  test "leaves a transfer that may pay an invoice", %{admin: admin, scope: scope} = context do
    work!(context, @december, 10)
    transfer!(admin)

    seed!(
      CostInvoice,
      %{
        invoice_number: "FV/1/2027",
        seller: "Acme Sp. z o.o.",
        seller_display_name: "Acme Sp. z o.o.",
        amount: Money.new!(:PLN, -1000),
        issue_date: ~D[2027-01-02],
        sale_date: ~D[2027-01-02],
        due_date: ~D[2027-01-16]
      },
      scope
    )

    assert match(scope) == %{}
  end

  test "leaves a transfer that invoice matching would link",
       %{admin: admin, scope: scope} = context do
    work!(context, @december, 10)
    transfer = transfer!(admin)

    seed!(
      CostInvoice,
      %{
        invoice_identifier: "12/2026",
        seller: "Jan Kowalski",
        seller_display_name: "Jan Kowalski",
        amount: Money.new!(:PLN, "-1000.50"),
        issue_date: ~D[2027-01-02],
        sale_date: ~D[2027-01-02],
        due_date: ~D[2027-01-16]
      },
      scope
    )

    assert match(scope) == %{}

    twin = transfer!(admin, %{remittance_information_unstructured: "Przelew"})
    assert match(scope) == %{}
    Ash.Seed.update!(twin, %{skip_invoicing: true})

    :ok = scope.tenant |> InvoiceMatching.matcher_scope() |> InvoiceMatching.match_cost_invoices()
    assert [%{id: id}] = Finances.list_transactions!(%{reconciliation: :matched}, scope: scope)
    assert id == transfer.id
  end

  test "leaves the payment of a B2B contractor to the invoice",
       %{admin: admin, scope: scope} = context do
    work!(context, @december, 10)

    seed!(
      UserEmploymentContract,
      %{
        member_id: context.member.id,
        blob_id: blob!(scope).id,
        starts_at: ~D[2025-01-01],
        contract_type: :b2b,
        salary: Money.new!(:PLN, 1000),
        status: :active
      },
      scope
    )

    transfer!(admin)
    assert match(scope) == %{}
  end

  test "without a stored account trusts the one a person linked before, unless two people share it",
       %{admin: admin, scope: scope} = context do
    store_account!(context.member, nil)
    work!(context, @november, 10)
    work!(context, @december, 10)

    november =
      transfer!(admin, %{
        booking_date: ~D[2027-01-08],
        remittance_information_unstructured: "Wynagrodzenie 11/2026"
      })

    december = transfer!(admin)
    assert match(scope) == %{}

    Finances.connect_transaction_salary!(
      november,
      %{salary_member_id: context.member.id, salary_month: @november},
      scope: scope
    )

    other = user_in_org_fixture(scope.tenant, %{role: :employee, name: "Anna Nowak"})
    other = store_account!(other.member, @account)
    assert match(scope) == %{november.id => @november}

    store_account!(other, nil)
    Ash.Seed.update!(december, %{creditor_name: "Maria Kowalska"})
    assert match(scope) == %{november.id => @november}

    Ash.Seed.update!(december, %{creditor_name: "KOWALSKI JAN"})
    rival = transfer!(admin, %{creditor_name: "J. Kowalski"})
    assert match(scope) == %{november.id => @november}

    Ash.Seed.update!(rival, %{skip_invoicing: true})
    assert match(scope) == %{november.id => @november, december.id => @december}
  end

  test "does not learn an account from its own links alone",
       %{admin: admin, scope: scope} = context do
    work!(context, @november, 10)
    work!(context, @december, 10)

    november = transfer!(admin, %{remittance_information_unstructured: "Wynagrodzenie 11/2026"})
    assert match(scope) == %{november.id => @november}

    store_account!(context.member, nil)
    transfer!(admin)
    assert match(scope) == %{november.id => @november}
  end

  test "the hourly job links new transfers and leaves those from before the start",
       %{admin: admin, scope: scope} = context do
    work!(context, @november, 10)
    work!(context, @december, 10)

    transfer!(admin, %{
      booking_date: ~D[2026-12-10],
      remittance_information_unstructured: "Wynagrodzenie 11/2026"
    })

    december = transfer!(admin)

    assert :ok = MatchingWorker.perform(%Oban.Job{args: %{"name" => "matching"}})

    assert linked(scope) == %{december.id => @december}
  end

  test "matches only within its organization", %{scope: scope} = context do
    work!(context, @december, 10)
    other_admin = admin_fixture()
    transfer!(other_admin)
    other_scope = Scope.new!(other_admin, other_admin.member.organization_id)

    assert match(scope) == %{}
    assert match(other_scope) == %{}
  end

  defp match(scope) do
    :ok = Finances.match_transaction_salaries(scope: matcher_scope(scope))
    linked(scope)
  end

  defp matcher_scope(scope), do: Scope.new!(%SystemActor{org_id: scope.tenant, role: :salary_matcher}, scope.tenant)

  defp linked(scope) do
    %{salary_assigned: true}
    |> Finances.list_transactions!(scope: scope)
    |> Map.new(&{&1.id, &1.salary_month})
  end

  defp paid_salaries(scope) do
    @december
    |> Finances.list_monthly_salaries!(scope: scope)
    |> Enum.filter(& &1.connected_transaction_id)
  end

  defp transfer!(admin, attributes \\ %{}) do
    unique = System.unique_integer([:positive])

    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          transaction_id: "TX-#{unique}",
          internal_transaction_id: "INT-#{unique}",
          bank_account_id: bank_account_fixture!(admin).id,
          organization_id: admin.member.organization_id,
          debtor_name: "Acme Sp. z o.o.",
          amount: Money.new!(:PLN, -1000),
          booking_date: ~D[2027-01-09],
          value_date: ~D[2027-01-09],
          creditor_name: "Jan Kowalski",
          creditor_account: "61109010140000071219812874",
          remittance_information_unstructured: "Wynagrodzenie 12/2026"
        },
        attributes
      )
    )
  end

  defp store_account!(member, account), do: Ash.Seed.update!(member, %{bank_account_number: account})

  defp work!(%{scope: scope, member: member} = context, month, hours, opts \\ []) do
    project = seed!(Project, %{name: "Projekt #{System.unique_integer([:positive])}"}, scope)
    start = DateTime.new!(month, ~T[08:00:00], "Etc/UTC")

    seed!(
      Session,
      %{
        member_id: member.id,
        project_id: project.id,
        title: "Praca",
        start_datetime: start,
        end_datetime: DateTime.shift(start, hour: hours)
      },
      scope
    )

    if Keyword.get(opts, :submitted?, true), do: submit!(context, month, hours)
  end

  defp submit!(%{scope: scope, member: member}, month, hours) do
    seed!(
      HoursRecord,
      %{
        member_id: member.id,
        blob_id: blob!(scope).id,
        month: month.month,
        year: month.year,
        number_of_hours: hours,
        submission_status: :submitted
      },
      scope
    )
  end

  defp blob!(scope) do
    unique = System.unique_integer([:positive])

    seed!(
      Blob,
      %{
        blob_path: "file-#{unique}.pdf",
        blob_checksum: "file-#{unique}",
        original_filename: "file.pdf"
      },
      scope
    )
  end

  defp seed!(resource, attributes, scope),
    do: Ash.Seed.seed!(resource, Map.put(attributes, :organization_id, scope.tenant), tenant: scope.tenant)
end
