defmodule Firmowid.Payroll.PayoutCalculationTest do
  @moduledoc "Checks net pay for 2026 against hand-computed examples and the limits of what is calculated."
  use ExUnit.Case, async: true

  alias Firmowid.LocalDate
  alias Firmowid.Payroll.PayoutCalculation

  # Both notices of the forecast average wage for the years 2020-2027 were out between
  # 3 November and 16 December of the year before, so 45 days can be too early to add the year.
  @days_ahead 45

  test "the rules of the next year are known #{@days_ahead} days before it" do
    date = Date.add(LocalDate.today(), @days_ahead)
    outcome = PayoutCalculation.calculate(declaration(), inputs(%{payout_date: date}))

    refute :tax_year in outcome.unsupported, """
    Payouts dated in #{date.year} are refused: Firmowid.StatutoryAmounts does not know that year.

    Add it as the module's documentation says. The notices are listed at
    https://api.sejm.gov.pl/eli/acts/MP/#{date.year - 1}. When they are not published yet, do not
    guess the amounts: lower @days_ahead in a separate pull request, to 14 for example, and this
    test fails again that many days before the year. Set it back to 45 when you add the year.
    """
  end

  describe "an employment contract with 10 000 zł gross" do
    test "standard costs and the whole PIT-2 reduction" do
      result =
        assert_pay(declaration(), inputs(),
          amount: "7147.39",
          gross: "10000",
          social: "1371.00",
          health: "776.61",
          tax: "705",
          ppk: "0",
          costs: "250",
          taxable: "8379"
        )

      assert result.variant == :uop
      refute result.youth_relief?
    end

    test "elevated costs without PIT-2" do
      assert_pay(declaration(%{employee_costs: :elevated, pit2: :none}), inputs(),
        amount: "6853.39",
        tax: "999",
        costs: "300",
        taxable: "8329"
      )
    end

    test "no costs and half of the PIT-2 reduction" do
      assert_pay(declaration(%{employee_costs: :none, pit2: :one_twenty_fourth}), inputs(),
        amount: "6967.39",
        tax: "885",
        costs: "0",
        taxable: "8629"
      )
    end

    test "a third of the PIT-2 reduction" do
      assert_pay(declaration(%{pit2: :one_thirty_sixth}), inputs(), amount: "6947.39", tax: "905")
    end

    test "the higher rate on request" do
      assert_pay(declaration(%{tax_mode: :higher}), inputs(), amount: "5471.39", tax: "2381")
    end

    test "the part of income above 120 000 zł is taxed at 32%" do
      assert_pay(declaration(), inputs(%{prior_taxable_income: "118000"}),
        amount: "5871.39",
        tax: "1981"
      )
    end

    test "pension contributions stop at the annual base of 282 600 zł, sickness does not" do
      assert_pay(declaration(), inputs(%{prior_social_base: "280000"}),
        amount: "7805.64",
        social: "537.76",
        health: "851.60",
        tax: "805",
        taxable: "9212"
      )
    end

    test "the employee's PPK contribution lowers the payout and the employer's raises the tax base" do
      participant = declaration(%{ppk: :participant, ppk_employee_rate: Decimal.new("2")})

      assert_pay(participant, inputs(), amount: "6947.39", ppk: "200", tax: "705")

      assert_pay(declaration(%{ppk: :participant, ppk_employee_rate: Decimal.new("4")}), inputs(), amount: "6747.39")

      transferred = inputs(%{employer_ppk_income: "150", employer_ppk_date: ~D[2026-02-10]})

      assert_pay(participant, transferred,
        amount: "6929.39",
        ppk: "200",
        tax: "723",
        taxable: "8529"
      )

      assert_pay(declaration(), transferred, amount: "7129.39", ppk: "0", tax: "723")
    end
  end

  describe "youth relief" do
    test "exempts the whole income below the annual limit" do
      result =
        assert_pay(declaration(%{youth_relief: :apply}), inputs(%{birthday: ~D[2003-03-01]}),
          amount: "7852.39",
          social: "1371.00",
          health: "776.61",
          tax: "0",
          costs: "0",
          taxable: "0"
        )

      assert result.youth_relief?
    end

    test "exempts only what is left of the 85 528 zł limit" do
      young = %{birthday: ~D[2003-03-01]}

      result =
        assert_pay(
          declaration(%{youth_relief: :apply}),
          inputs(Map.put(young, :prior_exempt_income, "80528")),
          amount: "7664.39",
          tax: "188",
          costs: "250",
          taxable: "4065"
        )

      assert result.youth_relief?

      used_up =
        assert_pay(
          declaration(%{youth_relief: :apply}),
          inputs(Map.put(young, :prior_exempt_income, "85528")),
          amount: "7147.39",
          tax: "705"
        )

      refute used_up.youth_relief?
    end

    test "applies on the 26th birthday and not the day after" do
      relief = declaration(%{youth_relief: :apply})

      on_birthday = assert_pay(relief, inputs(%{birthday: ~D[2000-02-10]}), amount: "7852.39")
      assert on_birthday.youth_relief?

      day_after = assert_pay(relief, inputs(%{birthday: ~D[2000-02-09]}), amount: "7147.39")
      refute day_after.youth_relief?
    end
  end

  describe "civil contracts with 5 000 zł gross" do
    test "a mandate with all contributions" do
      result =
        assert_pay(mandate_declaration(), mandate(),
          amount: "3512.19",
          social: "685.50",
          health: "388.31",
          tax: "414",
          costs: "862.90",
          taxable: "3452"
        )

      assert result.variant == :uz_social
    end

    test "a mandate without the voluntary sickness contribution" do
      assert_pay(mandate_declaration(%{sickness: false}), mandate(),
        amount: "3611.67",
        social: "563.00",
        health: "399.33",
        tax: "426",
        costs: "887.40",
        taxable: "3550"
      )
    end

    test "the sickness contribution of a mandate stops at 23 550 zł" do
      assert_pay(mandate_declaration(), mandate(%{gross: "30000"}),
        amount: "21200.97",
        social: "3954.98",
        health: "2344.05",
        tax: "2500",
        costs: "5209.00",
        taxable: "20836"
      )
    end

    test "a mandate beside a job that pays at least the minimum wage carries only health" do
      result =
        assert_pay(mandate_declaration(%{other_employment: :at_least_minimum}), mandate(),
          amount: "4070.00",
          social: "0",
          health: "450",
          tax: "480",
          costs: "1000",
          taxable: "4000"
        )

      assert result.variant == :uz_health
    end

    test "a student below 26 pays no contributions, and no tax with youth relief" do
      student = %{student: true, student_until: ~D[2026-02-11]}
      young = mandate(%{birthday: ~D[2003-03-01]})

      waived =
        assert_pay(mandate_declaration(student), young,
          amount: "4520.00",
          social: "0",
          health: "0",
          tax: "480"
        )

      assert waived.variant == :uz_student

      relief = Map.put(student, :youth_relief, :apply)
      assert_pay(mandate_declaration(relief), young, amount: "5000.00", tax: "0")
    end

    test "a specific-task contract carries only the tax" do
      result =
        assert_pay(
          declaration(%{pit2: :none, own_employer: false}),
          inputs(%{contract_type: :uod, gross: "5000"}),
          amount: "4520.00",
          social: "0",
          health: "0",
          tax: "480",
          costs: "1000"
        )

      assert result.variant == :uod_20
    end
  end

  describe "what is not calculated" do
    test "one reason for each unsupported fact" do
      for {changes, reason} <- [
            {%{contract_type: :b2b}, :b2b_taxation},
            {%{payout_date: ~D[2028-01-10]}, :tax_year},
            {%{payout_date: ~D[2025-12-31]}, :tax_year},
            {%{employment_active: false}, :inactive_contract},
            {%{single_payment: false}, :multiple_payments},
            {%{standard_pay: false}, :nonstandard_pay},
            {%{birthday: ~D[2026-02-11]}, :birthday},
            {%{gross: "-1"}, :negative_inputs},
            {%{prior_taxable_income: "-1"}, :negative_inputs},
            {%{prior_social_base: "-1"}, :negative_inputs},
            {%{prior_exempt_income: "-1"}, :negative_inputs},
            {%{employer_ppk_income: "-1"}, :negative_inputs},
            {%{employer_ppk_income: "150", employer_ppk_date: ~D[2026-02-11]}, :ppk_transfer_timing},
            {%{employer_ppk_income: "150", employer_ppk_date: ~D[2026-01-31]}, :ppk_transfer_timing},
            {%{gross: "1372"}, :health_contribution_cap}
          ] do
        assert_refused(declaration(), inputs(changes), reason)
      end

      for {changes, reason} <- [
            {%{tax_residency: :other}, :foreign_tax_residency},
            {%{pit0: :returning}, :pit0},
            {%{pit0: :family}, :pit0},
            {%{pit0: :senior}, :pit0},
            {%{preferential: :joint_below}, :preferential},
            {%{preferential: :single_above}, :preferential},
            {%{copyright_costs: true}, :copyright_costs},
            {%{tax_mode: :no_advance}, :no_advance},
            {%{ppk: :participant, ppk_employee_rate: Decimal.new("0.49")}, :ppk_employee_rate},
            {%{ppk: :participant, ppk_employee_rate: Decimal.new("4.01")}, :ppk_employee_rate},
            {%{ppk: :participant, ppk_employee_rate: Decimal.new("0.5")}, :reduced_ppk_rate},
            {%{ppk: :participant, ppk_employee_rate: Decimal.new("1.99")}, :reduced_ppk_rate}
          ] do
        assert_refused(declaration(changes), inputs(), reason)
      end
    end

    test "a low wage whose health contribution is certain is calculated" do
      assert_pay(declaration(), inputs(%{gross: "1373"}),
        amount: "1078.13",
        health: "106.63",
        tax: "0"
      )
    end

    test "civil contracts: one reason for each unsupported fact" do
      for {declared, changes, reason} <- [
            {%{own_employer: true}, %{}, :own_employer},
            {%{other_employment: :other}, %{}, :other_employment},
            {%{}, %{insurance_unchanged: false}, :insurance_status_change},
            {%{}, %{gross: "200"}, :small_civil_contract},
            {%{student: true, student_until: ~D[2026-02-09]}, %{birthday: ~D[2003-03-01]}, :student_status_change},
            {%{student: true, student_until: ~D[2026-02-10]}, %{birthday: ~D[2003-03-01]}, :student_status_change}
          ] do
        assert_refused(mandate_declaration(declared), mandate(changes), reason)
      end

      task = declaration(%{pit2: :none, own_employer: false})

      assert_refused(task, inputs(%{contract_type: :uod, gross: "200"}), :small_civil_contract)

      assert_refused(
        Map.put(task, :own_employer, true),
        inputs(%{contract_type: :uod}),
        :own_employer
      )

      with_ppk = %{
        contract_type: :uod,
        employer_ppk_income: "150",
        employer_ppk_date: ~D[2026-02-10]
      }

      assert_refused(task, inputs(with_ppk), :ppk_eligibility)
    end

    test "a civil payment above 200 zł is calculated" do
      assert %{status: :calculated} =
               PayoutCalculation.calculate(mandate_declaration(), mandate(%{gross: "200.01"}))
    end

    test "missing facts are named instead of assumed" do
      assert %{status: :incomplete, missing: [:applicable_declaration], result: nil} =
               PayoutCalculation.calculate(nil, inputs())

      assert %{status: :incomplete, missing: [:applicable_declaration]} =
               PayoutCalculation.calculate(declaration(%{applies_from: ~D[2026-02-11]}), inputs())

      assert %{status: :incomplete, missing: [:employer_ppk_date]} =
               PayoutCalculation.calculate(declaration(), inputs(%{employer_ppk_income: "150"}))

      assert %{status: :incomplete, missing: [:prior_social_base, :prior_taxable_income]} =
               PayoutCalculation.calculate(
                 declaration(),
                 inputs()
                 |> Map.put(:prior_social_base, nil)
                 |> Map.put(:prior_taxable_income, nil)
               )
    end
  end

  defp assert_pay(declaration, inputs, expected) do
    assert %{status: :calculated, missing: [], unsupported: [], result: result} =
             PayoutCalculation.calculate(declaration, inputs)

    for {field, amount} <- expected do
      actual = Map.fetch!(result, field)

      assert Money.equal?(actual, Money.new!(:PLN, amount)),
             "#{field}: expected #{amount}, got #{inspect(actual)}"
    end

    result
  end

  defp assert_refused(declaration, inputs, reason) do
    outcome = PayoutCalculation.calculate(declaration, inputs)

    assert {outcome.status, outcome.unsupported, outcome.result} == {:unsupported, [reason], nil},
           "expected #{reason}, got #{inspect(outcome)} for #{inspect({declaration, inputs})}"
  end

  defp declaration(changes \\ %{}) do
    Map.merge(
      %{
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
      changes
    )
  end

  defp mandate_declaration(changes \\ %{}) do
    declaration(
      Map.merge(
        %{
          pit2: :none,
          student: false,
          other_employment: :none,
          own_employer: false,
          sickness: true
        },
        changes
      )
    )
  end

  defp inputs(changes \\ %{}) do
    amounts = [
      :gross,
      :prior_taxable_income,
      :prior_social_base,
      :prior_exempt_income,
      :employer_ppk_income
    ]

    %{
      contract_type: :uop,
      payout_date: ~D[2026-02-10],
      gross: "10000",
      employment_active: true,
      single_payment: true,
      standard_pay: true,
      prior_taxable_income: "0",
      prior_social_base: "0",
      prior_exempt_income: "0",
      employer_ppk_income: "0"
    }
    |> Map.merge(changes)
    |> Map.new(fn {key, value} ->
      if key in amounts and is_binary(value), do: {key, Decimal.new(value)}, else: {key, value}
    end)
  end

  defp mandate(changes \\ %{}) do
    inputs(
      Map.merge(
        %{contract_type: :uz, gross: "5000", insurance_unchanged: true, birthday: ~D[1990-05-05]},
        changes
      )
    )
  end
end
