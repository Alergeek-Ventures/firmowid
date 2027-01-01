defmodule Firmowid.Payroll.PayoutCalculationTest do
  @moduledoc "Checks net pay for 2026 and 2027 against hand-computed examples and the limits of what is calculated."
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

    test "the tax rate changes exactly at 120 000 zł" do
      # 8 379 zł of taxable income: it ends exactly at the threshold, then one złoty above it.
      assert_pay(declaration(), inputs(%{prior_taxable_income: "111621"}),
        amount: "7147.39",
        tax: "705"
      )

      assert_pay(declaration(), inputs(%{prior_taxable_income: "111622"}),
        amount: "7146.39",
        tax: "706"
      )

      assert_pay(declaration(), inputs(%{prior_taxable_income: "130000"}),
        amount: "5471.39",
        tax: "2381"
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

    test "a PPK date without a transferred amount changes nothing" do
      for date <- [~D[2026-02-10], ~D[2026-01-31]] do
        assert_pay(declaration(), inputs(%{employer_ppk_date: date}),
          amount: "7147.39",
          tax: "705"
        )
      end
    end
  end

  describe "an employment contract with other pay" do
    test "the PIT-2 reduction is exactly 300 zł a month" do
      # 12% of 4 496 zł is 539.52 zł, so a reduction higher by 3 grosz would lower the tax to 239 zł.
      assert_pay(declaration(), inputs(%{gross: "5500"}),
        amount: "4078.81",
        social: "754.05",
        health: "427.14",
        tax: "240",
        taxable: "4496"
      )
    end

    test "a health contribution equal to the advance of 2021 is not reduced" do
      # 9% of 1 183.56 zł is 106.52 zł, and so is 17% of 884 zł, after costs of 300 zł, less 43.76 zł.
      assert_pay(declaration(%{employee_costs: :elevated}), inputs(%{gross: "1371.60"}),
        amount: "1077.04",
        social: "188.04",
        health: "106.52",
        tax: "0"
      )
    end

    test "a month without pay has a payout of 0 zł" do
      assert_pay(declaration(), inputs(%{gross: "0"}),
        amount: "0",
        social: "0",
        health: "0",
        tax: "0",
        taxable: "0"
      )
    end
  end

  describe "the amounts of 2027" do
    test "pension contributions stop at the annual base of 300 990 zł" do
      # 1 000 zł is left of the base: 97.60 + 15.00 + 245.00 zł.
      assert_pay(
        declaration(),
        inputs(%{payout_date: ~D[2027-02-10], prior_social_base: "299990"}),
        amount: "7947.58",
        social: "357.60",
        health: "867.82",
        tax: "827",
        taxable: "9392"
      )
    end

    test "the sickness contribution of a mandate stops at 25 082.50 zł" do
      assert_pay(mandate_declaration(), mandate(%{payout_date: ~D[2027-02-10], gross: "30000"}),
        amount: "21169.81",
        social: "3992.52",
        health: "2340.67",
        tax: "2497",
        costs: "5201.50",
        taxable: "20806"
      )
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

      assert_pay(
        declaration(%{youth_relief: :apply}),
        inputs(Map.put(young, :prior_exempt_income, "86000")),
        amount: "7147.39",
        tax: "705"
      )
    end

    test "the last złoty of the limit is still exempt" do
      # Of the contributions, 1 371.07 zł, the exempt złoty carries 0.14 zł, which is not deducted.
      result =
        assert_pay(
          declaration(%{youth_relief: :apply}),
          inputs(%{birthday: ~D[2003-03-01], prior_exempt_income: "85527", gross: "10000.50"}),
          amount: "7147.78",
          social: "1371.07",
          health: "776.65",
          tax: "705",
          taxable: "8379"
        )

      assert result.youth_relief?
    end

    test "the costs are not higher than the income above the limit" do
      # 100 zł is above the limit; its contributions are 13.71 zł and would leave less than the costs.
      assert_pay(
        declaration(%{youth_relief: :apply}),
        inputs(%{birthday: ~D[2003-03-01], prior_exempt_income: "75628"}),
        amount: "7852.39",
        tax: "0",
        costs: "100",
        taxable: "0"
      )
    end

    test "a mandate partly above the limit deducts only the contributions of that part" do
      relief = mandate_declaration(%{youth_relief: :apply})
      young = %{birthday: ~D[2003-03-01]}

      # 2 000 zł is exempt: 685.50 - 274.20 = 411.30 zł of contributions is deducted.
      assert_pay(relief, mandate(Map.put(young, :prior_exempt_income, "83528")),
        amount: "3677.19",
        social: "685.50",
        health: "388.31",
        tax: "249",
        costs: "517.74",
        taxable: "2071"
      )

      # The pay equals the monthly sickness limit: 3 228.71 - 685.50 = 2 543.21 zł is deducted.
      assert_pay(
        relief,
        mandate(Map.merge(young, %{prior_exempt_income: "80528", gross: "23550"})),
        amount: "16955.37",
        social: "3228.71",
        health: "1828.92",
        tax: "1537",
        costs: "3201.36",
        taxable: "12805"
      )
    end

    test "the limit used up in the month that exceeds a contribution limit or has a PPK transfer is not calculated" do
      young = %{birthday: ~D[2003-03-01], prior_exempt_income: "80528"}
      transfer = %{employer_ppk_income: "150", employer_ppk_date: ~D[2026-02-10]}

      for changes <- [
            %{prior_social_base: "280000"},
            transfer,
            %{transfer | employer_ppk_income: "1"},
            Map.put(transfer, :prior_exempt_income, "85527")
          ] do
        assert_refused(
          declaration(%{youth_relief: :apply}),
          inputs(Map.merge(young, changes)),
          :exempt_social_allocation
        )
      end

      for changes <- [%{gross: "6000", prior_social_base: "280000"}, %{gross: "30000"}] do
        assert_refused(
          mandate_declaration(%{youth_relief: :apply}),
          mandate(Map.merge(young, changes)),
          :exempt_social_allocation
        )
      end

      # The pay fills the annual base of 282 600 zł exactly.
      assert_pay(
        declaration(%{youth_relief: :apply}),
        inputs(Map.put(young, :prior_social_base, "272600")),
        amount: "7664.39",
        social: "1371.00",
        tax: "188"
      )
    end

    test "a PPK transfer and a payout on two sides of the 26th birthday are not calculated" do
      relief = %{youth_relief: :apply}
      transfer = %{employer_ppk_income: "150", employer_ppk_date: ~D[2026-02-05]}
      after_birthday = Map.put(transfer, :birthday, ~D[2000-02-05])

      for changes <- [after_birthday, %{after_birthday | employer_ppk_income: "1"}] do
        assert_refused(declaration(relief), inputs(changes), :exempt_social_allocation)
      end

      assert_refused(
        mandate_declaration(relief),
        mandate(after_birthday),
        :exempt_social_allocation
      )

      # Without the relief, or without a transferred amount, the birthday does not matter.
      assert_pay(declaration(), inputs(after_birthday), amount: "7129.39", tax: "723")

      assert_pay(declaration(relief), inputs(%{after_birthday | employer_ppk_income: "0"}), amount: "7147.39")

      # On the birthday itself both are still exempt.
      on_birthday = Map.put(transfer, :birthday, ~D[2000-02-10])
      assert_pay(declaration(relief), inputs(on_birthday), amount: "7852.39", tax: "0")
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

      below_minimum =
        assert_pay(mandate_declaration(%{other_employment: :below_minimum}), mandate(), amount: "3512.19")

      assert below_minimum.variant == :uz_social

      # Below 26 but not a student.
      assert_pay(mandate_declaration(), mandate(%{birthday: ~D[2003-03-01]}), amount: "3512.19")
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
            {%{contract_type: :internship}, :contract_type},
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
            {%{employer_ppk_income: "1", employer_ppk_date: ~D[2026-01-31]}, :ppk_transfer_timing},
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
            {%{preferential: :joint_above}, :preferential},
            {%{preferential: :single_below}, :preferential},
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

    test "a tax on the employer's PPK contribution that is higher than the pay" do
      unpaid = %{gross: "0", employer_ppk_income: "150", employer_ppk_date: ~D[2026-02-10]}

      # 12% of 150 zł, with neither costs nor PIT-2 to lower it.
      assert_refused(
        declaration(%{employee_costs: :none, pit2: :none}),
        inputs(unpaid),
        :negative_payout
      )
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
            {%{}, %{gross: "1"}, :small_civil_contract},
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
      assert_refused(task, inputs(%{with_ppk | employer_ppk_income: "1"}), :ppk_eligibility)
    end

    test "PPK with a mandate that has no pension contributions" do
      participant = %{ppk: :participant, ppk_employee_rate: Decimal.new("2")}
      student = Map.merge(participant, %{student: true, student_until: ~D[2026-09-30]})

      assert_refused(
        mandate_declaration(student),
        mandate(%{birthday: ~D[2003-03-01]}),
        :ppk_eligibility
      )

      assert_refused(
        mandate_declaration(Map.put(participant, :other_employment, :at_least_minimum)),
        mandate(),
        :ppk_eligibility
      )
    end

    test "a civil payment above 200 zł is calculated, and so is one of 0 zł" do
      assert %{status: :calculated} =
               PayoutCalculation.calculate(mandate_declaration(), mandate(%{gross: "200.01"}))

      assert_pay(mandate_declaration(), mandate(%{gross: "0"}), amount: "0")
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

    test "an employment contract: each missing fact is named" do
      young = %{birthday: ~D[2003-03-01]}

      for field <- [
            :contract_type,
            :payout_date,
            :gross,
            :employment_active,
            :single_payment,
            :standard_pay,
            :employer_ppk_income
          ] do
        assert_missing(declaration(), inputs(%{field => nil}), [field])
      end

      for field <- [
            :received_on,
            :applies_from,
            :tax_residency,
            :pit2,
            :pit0,
            :tax_mode,
            :preferential,
            :copyright_costs,
            :ppk,
            :employee_costs,
            :youth_relief
          ] do
        assert_missing(declaration(%{field => nil}), inputs(), [field])
      end

      assert_missing(declaration(%{ppk: :participant}), inputs(), [:ppk_employee_rate])
      assert_missing(declaration(), inputs(%{employer_ppk_income: "1"}), [:employer_ppk_date])

      relief = declaration(%{youth_relief: :apply})
      assert_missing(relief, inputs(), [:birthday])

      assert_missing(relief, inputs(Map.put(young, :prior_exempt_income, nil)), [
        :prior_exempt_income
      ])

      assert_missing(relief, inputs(Map.put(young, :payout_date, nil)), [:payout_date])

      assert %{status: :unsupported, missing: [:request_year], unsupported: [:no_advance]} =
               PayoutCalculation.calculate(declaration(%{tax_mode: :no_advance}), inputs())
    end

    test "civil contracts: each missing fact is named" do
      young = %{birthday: ~D[2003-03-01]}

      for field <- [:student, :other_employment, :own_employer, :youth_relief, :sickness] do
        assert_missing(mandate_declaration(%{field => nil}), mandate(), [field])
      end

      for field <- [:insurance_unchanged, :birthday, :prior_social_base] do
        assert_missing(mandate_declaration(), mandate(%{field => nil}), [field])
      end

      assert_missing(
        mandate_declaration(%{youth_relief: :apply}),
        mandate(Map.put(young, :prior_exempt_income, nil)),
        [:prior_exempt_income]
      )

      assert_missing(
        declaration(%{pit2: :none}),
        inputs(%{contract_type: :uod, gross: "5000"}),
        [:own_employer]
      )
    end

    test "a mandate asks about sickness insurance only once the student status is known" do
      young = %{birthday: ~D[2003-03-01]}

      assert_missing(mandate_declaration(%{student: nil, sickness: nil}), mandate(), [:student])
      assert_missing(mandate_declaration(%{sickness: nil}), mandate(young), [:sickness])

      assert_missing(mandate_declaration(%{student: true, sickness: nil}), mandate(young), [
        :student_until
      ])

      assert_missing(
        mandate_declaration(%{student: true, student_until: ~D[2026-09-30]}),
        mandate(Map.put(young, :payout_date, nil)),
        [:payout_date]
      )

      # From 26 on, the last day of the studies no longer matters.
      assert %{missing: [], unsupported: [:student_status_change]} =
               PayoutCalculation.calculate(mandate_declaration(%{student: true}), mandate())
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

  defp assert_missing(declaration, inputs, missing) do
    outcome = PayoutCalculation.calculate(declaration, inputs)

    assert outcome == %{status: :incomplete, missing: missing, unsupported: [], result: nil},
           "expected #{inspect(missing)}, got #{inspect(outcome)} for #{inspect({declaration, inputs})}"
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
