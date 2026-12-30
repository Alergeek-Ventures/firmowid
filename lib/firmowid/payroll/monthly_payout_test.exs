defmodule Firmowid.Payroll.MonthlyPayoutTest do
  @moduledoc "Checks automatic payroll amounts and the completeness of their source facts."
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  alias Firmowid.Blobs.Blob
  alias Firmowid.Payroll
  alias Firmowid.Payroll.MemberPayrollInput
  alias Firmowid.Payroll.PayoutCalculation
  alias Firmowid.Payroll.UserEmploymentContract
  alias Firmowid.Payroll.UserSalary
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Timetracker.HoursRecord

  setup do
    admin = admin_fixture()
    employee = user_in_org_fixture(admin.member.organization_id)
    organization_id = admin.member.organization_id

    %{
      admin: admin,
      employee: employee,
      organization_id: organization_id,
      scope: %Scope{actor: admin, tenant: organization_id},
      processor_scope: processor_scope(organization_id)
    }
  end

  test "calculates a complete monthly payout from its declaration and sourced facts", %{
    employee: employee,
    organization_id: organization_id,
    scope: scope
  } do
    month = ~D[2026-01-01]
    payout_date = ~D[2026-02-02]

    contract_fixture!(employee, organization_id, %{
      starts_at: ~D[2025-12-01],
      status: :active,
      contract_type: :uop,
      payout_day: 10,
      payout_month_offset: 1
    })

    declaration_fixture!(employee, scope, %{
      received_on: ~D[2026-01-01],
      applies_from: ~D[2026-01-01],
      pit2: :one_twelfth
    })

    monthly_input =
      monthly_input!(employee, scope, %{
        salary_month: month,
        payout_date: payout_date,
        payout_date_basis: :actual,
        gross: Decimal.new("6000"),
        prior_taxable_income: Decimal.new("0"),
        prior_social_base: Decimal.new("0"),
        prior_exempt_income: Decimal.new("0"),
        employer_ppk_income: Decimal.new("0"),
        single_payment: true,
        standard_pay: true
      })

    calculation = monthly_payout!(employee, scope, month)

    assert calculation.status == :calculated
    assert calculation.month == month
    assert calculation.payout_date == payout_date
    assert calculation.payout_date_basis == :actual
    assert Decimal.equal?(Money.to_decimal(calculation.gross), Decimal.new("6000"))

    assert Decimal.equal?(
             Money.to_decimal(calculation.result.amount),
             Decimal.new("4420.43")
           )

    MemberPayrollInput.update!(monthly_input, %{payout_date: nil, payout_date_basis: nil}, scope: scope)

    planned = monthly_payout!(employee, scope, month)
    assert planned.status == :calculated
    assert planned.payout_date == ~D[2026-02-10]
    assert planned.payout_date_basis == :planned
    assert Money.equal?(planned.result.amount, calculation.result.amount)
  end

  test "applies the contribution limits of the payout year, not the salary month", %{
    employee: employee,
    organization_id: organization_id,
    scope: scope
  } do
    month = ~D[2026-12-01]

    contract_fixture!(employee, organization_id, %{})
    declaration_fixture!(employee, scope, %{})

    # A prior base equal to the whole 2026 limit is artificial for January. It shows
    # which limit applies: 2026 leaves no pension base, 2027 leaves 18,390 PLN.
    monthly_input =
      monthly_input!(employee, scope, %{
        salary_month: month,
        payout_date: ~D[2026-12-31],
        payout_date_basis: :planned,
        gross: Decimal.new("10000"),
        prior_taxable_income: Decimal.new("0"),
        prior_social_base: Decimal.new("282600"),
        prior_exempt_income: Decimal.new("0"),
        employer_ppk_income: Decimal.new("0"),
        single_payment: true,
        standard_pay: true
      })

    paid_in_2026 = monthly_payout!(employee, scope, month)
    assert Money.equal?(paid_in_2026.result.amount, Money.new!(:PLN, "8036.05"))

    # Given again, because a payout moved to another year drops the old year's balances.
    balances =
      Map.take(monthly_input, [:prior_taxable_income, :prior_social_base, :prior_exempt_income])

    monthly_input =
      MemberPayrollInput.update!(monthly_input, Map.put(balances, :payout_date, ~D[2027-01-04]), scope: scope)

    paid_in_2027 = monthly_payout!(employee, scope, month)
    assert paid_in_2027.unsupported == []
    assert Money.equal?(paid_in_2027.result.amount, Money.new!(:PLN, "7147.39"))

    # 5,000 PLN below the 2027 limit of 300,990: half of the gross pays pension contributions.
    monthly_input =
      MemberPayrollInput.update!(monthly_input, %{prior_social_base: Decimal.new("295990")}, scope: scope)

    crossing = monthly_payout!(employee, scope, month)
    assert Money.equal?(crossing.result.social, Money.new!(:PLN, "808.00"))
    assert Money.equal?(crossing.result.amount, Money.new!(:PLN, "7591.72"))

    MemberPayrollInput.update!(monthly_input, Map.put(balances, :payout_date, ~D[2028-01-03]), scope: scope)

    paid_in_2028 = monthly_payout!(employee, scope, month)
    assert paid_in_2028.result == nil
    assert paid_in_2028.unsupported == [:tax_year]
  end

  test "caps voluntary sickness insurance at the monthly limit of the payout year" do
    declaration = %{
      received_on: ~D[2026-01-01],
      applies_from: ~D[2026-01-01],
      tax_residency: :poland,
      pit2: :one_twelfth,
      pit0: :none,
      tax_mode: :standard,
      preferential: :none,
      copyright_costs: false,
      ppk: :none,
      youth_relief: :waived,
      student: false,
      other_employment: :none,
      own_employer: false,
      sickness: true
    }

    inputs = %{
      contract_type: :uz,
      gross: Decimal.new("26000"),
      employment_active: true,
      single_payment: true,
      standard_pay: true,
      insurance_unchanged: true,
      employer_ppk_date: nil,
      employer_ppk_income: Decimal.new(0),
      prior_taxable_income: Decimal.new(0),
      prior_social_base: Decimal.new(0),
      prior_exempt_income: Decimal.new(0),
      birthday: ~D[1990-01-01]
    }

    # 11.26% of the gross plus 2.45% of the limit: 23,550 PLN in 2026, 25,082.50 PLN in 2027.
    for {payout_date, social, amount} <- [
          {~D[2026-12-31], "3504.58", "18610.83"},
          {~D[2027-01-04], "3542.12", "18580.67"}
        ] do
      outcome =
        PayoutCalculation.calculate(declaration, Map.put(inputs, :payout_date, payout_date))

      assert outcome.status == :calculated
      assert Money.equal?(outcome.result.social, Money.new!(:PLN, social))
      assert Money.equal?(outcome.result.amount, Money.new!(:PLN, amount))
    end
  end

  test "never counts balances of an unknown year towards a payout", %{
    employee: employee,
    organization_id: organization_id,
    scope: scope
  } do
    month = ~D[2026-12-01]
    contract_fixture!(employee, organization_id, %{payout_day: 10, payout_month_offset: 1})
    declaration_fixture!(employee, scope, %{})

    # This base leaves 2,990 PLN below the 2027 limit.
    monthly_input =
      month
      |> monthly_facts(employee.member.id)
      |> Map.merge(%{
        payout_date: nil,
        payout_date_basis: nil,
        prior_social_base: Decimal.new("298000")
      })
      |> MemberPayrollInput.create!(scope: scope)

    planned = monthly_payout!(employee, scope, month)
    # 10 January 2027 is a Sunday.
    assert planned.payout_date == ~D[2027-01-08]
    assert planned.result == nil
    assert Enum.sort(planned.missing) == [:payout_date, :prior_social_base, :prior_taxable_income]

    # A date alone does not say which year the balances are from, whichever year it is in.
    undated = %{
      payout_date: nil,
      prior_social_base: Decimal.new("298000"),
      prior_taxable_income: Decimal.new(0)
    }

    monthly_input =
      Enum.reduce([~D[2026-12-30], ~D[2027-01-08]], monthly_input, fn payout_date, monthly_input ->
        dated_input =
          MemberPayrollInput.update!(
            monthly_input,
            %{payout_date: payout_date, payout_date_basis: :planned},
            scope: scope
          )

        dated = monthly_payout!(employee, scope, month)
        assert dated.result == nil
        assert Enum.sort(dated.missing) == [:prior_social_base, :prior_taxable_income]

        MemberPayrollInput.update!(dated_input, undated, scope: scope)
      end)

    # Stated again together with the date, also when equal to the stored ones, they count.
    MemberPayrollInput.update!(monthly_input, %{undated | payout_date: ~D[2027-01-08]}, scope: scope)

    assert Money.equal?(
             monthly_payout!(employee, scope, month).result.amount,
             Money.new!(:PLN, "4687.86")
           )
  end

  test "does not calculate without a payout date or required opening balances", %{
    employee: employee,
    organization_id: organization_id,
    scope: scope
  } do
    month = ~D[2026-01-01]

    contract_fixture!(employee, organization_id, %{
      starts_at: ~D[2025-12-01],
      status: :active,
      contract_type: :uop
    })

    declaration_fixture!(employee, scope, %{
      received_on: ~D[2026-01-01],
      applies_from: ~D[2026-01-01],
      pit2: :one_twelfth
    })

    {:ok, monthly_input} =
      month
      |> monthly_facts(employee.member.id)
      |> Map.merge(%{payout_date: nil, gross: nil})
      |> MemberPayrollInput.create(scope: scope)

    without_date = monthly_payout!(employee, scope, month)

    assert without_date.result == nil
    assert without_date.gross == nil
    assert :payout_date in without_date.missing
    assert :applicable_declaration in without_date.missing
    assert :hours_record in without_date.missing

    {:ok, monthly_input} =
      MemberPayrollInput.update(monthly_input, %{payout_date: ~D[2026-02-02]}, scope: scope)

    {:ok, _monthly_input} =
      MemberPayrollInput.update(
        monthly_input,
        %{prior_social_base: nil, prior_taxable_income: nil},
        scope: scope
      )

    without_balances = monthly_payout!(employee, scope, month)

    assert without_balances.result == nil
    assert :prior_social_base in without_balances.missing
    assert :prior_taxable_income in without_balances.missing
  end

  test "plans a payout day the month does not have for the last day of that month", %{
    employee: employee,
    organization_id: organization_id,
    scope: scope
  } do
    contract_fixture!(employee, organization_id, %{})
    [contract] = Payroll.list_employment_contracts!(%{}, scope: scope)

    # {salary month, offset, planned dates for payout days 29, 30 and 31}
    # 28 February, 30 and 31 January 2027 fall on a weekend, so the Friday before them.
    for {month, offset, dates} <- [
          {~D[2027-01-01], 1, [~D[2027-02-26], ~D[2027-02-26], ~D[2027-02-26]]},
          {~D[2028-01-01], 1, [~D[2028-02-29], ~D[2028-02-29], ~D[2028-02-29]]},
          {~D[2027-04-01], 0, [~D[2027-04-29], ~D[2027-04-30], ~D[2027-04-30]]},
          {~D[2026-12-01], 1, [~D[2027-01-29], ~D[2027-01-29], ~D[2027-01-29]]}
        ],
        {day, date} <- Enum.zip([29, 30, 31], dates) do
      Ash.Seed.update!(contract, %{payout_day: day, payout_month_offset: offset})
      payout = monthly_payout!(employee, scope, month)

      assert {day, payout.payout_date, payout.payout_date_basis} == {day, date, :planned}
    end
  end

  test "plans an employment contract's payout due on a day off for the working day before", %{
    employee: employee,
    organization_id: organization_id,
    scope: scope
  } do
    contract_fixture!(employee, organization_id, %{})

    planned = fn type, month, offset, day ->
      # Read again: an update of a stale record skips a value equal to the one it holds.
      [contract] = Payroll.list_employment_contracts!(%{}, scope: scope)

      Ash.Seed.update!(contract, %{
        contract_type: type,
        payout_day: day,
        payout_month_offset: offset
      })

      payout = monthly_payout!(employee, scope, month)
      assert payout.payout_date_basis == :planned
      payout.payout_date
    end

    # {salary month, offset, payout day, due date, planned date}
    for {month, offset, day, due, date} <- [
          # A public holiday on a Friday, then a weekend.
          {~D[2027-01-01], 0, 1, ~D[2027-01-01], ~D[2026-12-31]},
          {~D[2027-01-01], 0, 2, ~D[2027-01-02], ~D[2026-12-31]},
          {~D[2026-12-01], 1, 3, ~D[2027-01-03], ~D[2026-12-31]},
          {~D[2026-12-01], 1, 4, ~D[2027-01-04], ~D[2027-01-04]},
          # Corpus Christi, a Thursday.
          {~D[2027-05-01], 0, 27, ~D[2027-05-27], ~D[2027-05-26]},
          # Christmas Eve to a Sunday.
          {~D[2026-12-01], 0, 27, ~D[2026-12-27], ~D[2026-12-23]}
        ] do
      assert {due, planned.(:uop, month, offset, day)} == {due, date}

      # The Labour Code does not cover the other contracts.
      for type <- [:uz, :uod, :b2b],
          do: assert({type, planned.(type, month, offset, day)} == {type, due})
    end
  end

  test "counts a January payout moved to 31 December towards the limits of the year it is paid in",
       %{
         employee: employee,
         organization_id: organization_id,
         scope: scope
       } do
    month = ~D[2027-01-01]
    contract_fixture!(employee, organization_id, %{payout_day: 1, payout_month_offset: 0})
    declaration_fixture!(employee, scope, %{})

    # Without a payout date the balances of a January row are those of 2027, so they must not
    # count towards the limits of 2026.
    monthly_input =
      month
      |> monthly_facts(employee.member.id)
      |> Map.merge(%{payout_date: nil, payout_date_basis: nil, gross: Decimal.new("10000")})
      |> MemberPayrollInput.create!(scope: scope)

    planned = monthly_payout!(employee, scope, month)
    assert planned.payout_date == ~D[2026-12-31]
    assert planned.result == nil
    assert Enum.sort(planned.missing) == [:payout_date, :prior_social_base, :prior_taxable_income]

    # A base equal to the whole 2026 limit leaves no pension base; 2027 would leave 18,390 PLN.
    monthly_input =
      MemberPayrollInput.update!(
        monthly_input,
        %{
          payout_date: planned.payout_date,
          payout_date_basis: :planned,
          prior_taxable_income: Decimal.new(0),
          prior_social_base: Decimal.new("282600")
        },
        scope: scope
      )

    assert Money.equal?(
             monthly_payout!(employee, scope, month).result.amount,
             Money.new!(:PLN, "8036.05")
           )

    # A date someone entered stays, also on a day off.
    MemberPayrollInput.update!(monthly_input, %{payout_date: month, payout_date_basis: :actual}, scope: scope)

    entered = monthly_payout!(employee, scope, month)
    assert {entered.payout_date, entered.payout_date_basis} == {month, :actual}
  end

  test "document imports preserve known values and retain explicit zero and false", %{
    employee: employee,
    organization_id: organization_id,
    scope: scope,
    processor_scope: processor_scope
  } do
    month = ~D[2026-01-01]
    source_blob = blob_fixture!(organization_id)

    {:ok, existing} =
      month
      |> monthly_facts(employee.member.id)
      |> Map.merge(%{
        payout_date: ~D[2026-02-02],
        gross: Decimal.new("1000"),
        prior_taxable_income: Decimal.new("9000"),
        single_payment: true,
        source_blob_id: source_blob.id
      })
      |> MemberPayrollInput.create(scope: scope)

    {:ok, imported} =
      MemberPayrollInput.import_from_document(
        %{
          member_id: employee.member.id,
          salary_month: month,
          source_blob_id: nil,
          payout_date: nil,
          gross: Decimal.new("0"),
          prior_taxable_income: nil,
          single_payment: false
        },
        scope: processor_scope
      )

    assert imported.id == existing.id
    assert imported.payout_date == ~D[2026-02-02]
    assert Decimal.equal?(imported.gross, Decimal.new("0"))
    assert Decimal.equal?(imported.prior_taxable_income, Decimal.new("9000"))
    assert imported.single_payment == false
    assert imported.source_blob_id == source_blob.id

    for missing_member <- [nil, ""] do
      assert {:error, _} =
               MemberPayrollInput.import_from_document(
                 %{member_id: missing_member, salary_month: month, gross: Decimal.new(9999)},
                 scope: processor_scope
               )
    end

    [unchanged] =
      MemberPayrollInput.list!(%{member_id: employee.member.id, salary_month: month},
        scope: scope
      )

    assert Decimal.equal?(unchanged.gross, Decimal.new(0))
  end

  test "a document import moving the payout to another year drops the old year's balances", %{
    employee: employee,
    scope: scope,
    processor_scope: processor_scope
  } do
    month = ~D[2026-12-01]

    month
    |> monthly_facts(employee.member.id)
    |> Map.merge(%{payout_date: ~D[2026-12-31], prior_social_base: Decimal.new("110000")})
    |> MemberPayrollInput.create!(scope: scope)

    # Extracted dates reach the import as ISO 8601 strings.
    {:ok, imported} =
      MemberPayrollInput.import_from_document(
        %{
          member_id: employee.member.id,
          salary_month: month,
          payout_date: "2027-01-04",
          prior_taxable_income: Decimal.new("0"),
          prior_social_base: nil
        },
        scope: processor_scope
      )

    assert imported.payout_date == ~D[2027-01-04]
    assert Decimal.equal?(imported.gross, Decimal.new("6000"))
    assert Decimal.equal?(imported.prior_taxable_income, Decimal.new("0"))
    assert imported.prior_social_base == nil
    assert imported.prior_exempt_income == nil
  end

  test "uses submitted hours rather than silently treating missing sessions as zero", %{
    employee: employee,
    organization_id: organization_id,
    scope: scope
  } do
    month = ~D[2026-01-01]
    salary = contract_fixture!(employee, organization_id, %{})
    Ash.Seed.update!(salary, %{hourly_rate: Decimal.new("100.0001")})
    declaration_fixture!(employee, scope, %{})

    MemberPayrollInput.create!(Map.put(monthly_facts(month, employee.member.id), :gross, nil),
      scope: scope
    )

    hours =
      Ash.Seed.seed!(HoursRecord, %{
        member_id: employee.member.id,
        organization_id: organization_id,
        blob_id: blob_fixture!(organization_id).id,
        month: 1,
        year: 2026,
        number_of_hours: 60,
        submission_status: :submitted
      })

    calculation = monthly_payout!(employee, scope, month)
    assert calculation.status == :calculated
    assert Money.equal?(calculation.gross, Money.new!(:PLN, "6000.01"))
    assert Money.equal?(calculation.result.amount, Money.new!(:PLN, "4420.44"))

    Ash.Seed.update!(hours, %{submission_status: :withdrawn})
    calculation = monthly_payout!(employee, scope, month)
    assert calculation.result == nil
    assert :hours_record in calculation.missing
  end

  defp monthly_payout!(employee, scope, month) do
    [salary] =
      Payroll.list_salaries!(%{active_at: Date.end_of_month(month)},
        query: [filter: [member_id: [in: [employee.member.id]]]],
        load: [monthly_payout: [month: month]],
        scope: scope
      )

    salary.monthly_payout
  end

  defp monthly_input!(employee, scope, attrs) do
    attrs
    |> Map.put_new(:member_id, employee.member.id)
    |> MemberPayrollInput.create!(scope: scope)
  end

  defp monthly_facts(month, member_id) do
    %{
      member_id: member_id,
      salary_month: month,
      payout_date: ~D[2026-02-02],
      payout_date_basis: :actual,
      gross: Decimal.new("6000"),
      prior_taxable_income: Decimal.new("0"),
      prior_social_base: Decimal.new("0"),
      prior_exempt_income: Decimal.new("0"),
      employer_ppk_income: Decimal.new("0"),
      single_payment: true,
      standard_pay: true
    }
  end

  defp declaration_fixture!(employee, scope, attrs) do
    Payroll.create_tax_declaration!(
      Map.merge(
        %{
          member_id: employee.member.id,
          received_on: ~D[2026-01-01],
          applies_from: ~D[2026-01-01],
          tax_residency: :poland,
          pit2: :one_twelfth,
          employee_costs: :standard,
          youth_relief: :waived,
          pit0: :none,
          tax_mode: :standard,
          preferential: :none,
          copyright_costs: false,
          ppk: :none
        },
        attrs
      ),
      scope: scope
    )
  end

  defp contract_fixture!(employee, organization_id, attrs) do
    blob = blob_fixture!(organization_id)

    Ash.Seed.seed!(
      UserEmploymentContract,
      Map.merge(
        %{
          organization_id: organization_id,
          member_id: employee.member.id,
          starts_at: ~D[2025-12-01],
          salary: Money.new!(:PLN, Decimal.new("100")),
          blob_id: blob.id,
          status: :active,
          contract_type: :uop
        },
        attrs
      )
    )

    Ash.Seed.seed!(UserSalary, %{
      member_id: employee.member.id,
      organization_id: organization_id,
      hourly_rate: Decimal.new("100"),
      starts_at: ~U[2025-12-01 00:00:00Z]
    })
  end

  defp blob_fixture!(organization_id) do
    Ash.Seed.seed!(Blob, %{
      blob_path: "/test/payroll/#{System.unique_integer([:positive])}.pdf",
      blob_checksum: "payroll-#{System.unique_integer([:positive])}",
      original_filename: "payroll.pdf",
      organization_id: organization_id
    })
  end

  defp processor_scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :document_blob_processor},
      tenant: organization_id
    }
  end
end
