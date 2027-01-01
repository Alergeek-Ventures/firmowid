# What scripts/mutation_test.exs measures.
#
# files       The code that is changed, one place at a time.
# support     Other files the tests need, loaded first.
# tests       Its tests. They may use neither the database nor the application.
# level       The percentage of the changes that the tests detected when it was last set. The weekly
#             run (.github/workflows/mutation-test.yml) opens an issue when they detect less. Raise it
#             after adding tests; lower it only with a reason in the pull request.
# no_effect   Changes that cannot alter any result, with the reason. They do not count.
# known_gaps  Changes that alter a result and that no test notices yet. They count as undetected; the
#             report shows them apart from new ones. Remove a gap here once a test closes it.
#
# The report names each change exactly as it is written here. Editing the line changes the name. #2 is
# the second equal change in the function, so check it here after reordering equal lines.
[
  %{
    name: "Net pay",
    files: ["lib/firmowid/payroll/payout_calculation.ex", "lib/firmowid/statutory_amounts.ex"],
    support: [
      "lib/test/support/golden.ex",
      "lib/firmowid/local_date.ex",
      "lib/firmowid/statutory_amounts.ex"
    ],
    tests: [
      "lib/firmowid/payroll/payout_calculation_test.exs",
      "lib/firmowid/payroll/payout_calculation_golden_test.exs"
    ],
    level: 75.8,
    no_effect: [
      {"Every amount is a whole number of grosz by then.",
       [
         "calculate_complete/2: {key, Money.new(:PLN, D.round(amount, 2, :half_up))} [:half_up => :down]"
       ]},
      {"All income is exempt, so there is nothing left to deduct from.",
       [
         "deductible_social/6: D.compare(exempt, income) == :eq -> D.new(0) [0 => 1]"
       ]},
      {"The contributions of a part of the pay are never higher than those of the whole.",
       [
         "deductible_social/6: true -> social |> D.sub(social(declaration, inputs, variant, exempt)) |> positive() [without |> positive()]"
       ]},
      {"Civil contracts: a payment of 0 zł has a contribution of 0, those up to 200 zł are refused before, and above that 17% of 80% of the base always exceeds the 9% health contribution.",
       [
         "health_cap_possible?/4: defp health_cap_possible?(inputs, variant, social, health) when variant in [:uop, :uz_social, :uz_health] do [without :uz_social]",
         "health_cap_possible?/4: defp health_cap_possible?(inputs, variant, social, health) when variant in [:uop, :uz_social, :uz_health] do [without :uz_health]",
         "health_cap_possible?/4: |> D.mult(rules.tax_rate) [without |> D.mult(rules.tax_rate)] #2",
         "health_cap_possible?/4: |> D.round(0, :half_up) [without |> D.round(0, :half_up)] #2",
         "health_cap_possible?/4: |> positive() [without |> positive()] #3",
         "health_cap_possible?/4: |> D.sub(percent(base, 20)) [without |> D.sub(percent(base, 20))]",
         "health_cap_possible?/4: |> D.sub(percent(base, 20)) [sub => add]",
         "health_cap_possible?/4: |> D.sub(percent(base, 20)) [20 => 21]",
         "health_cap_possible?/4: |> D.round(0, :half_up) [0 => 1] #2",
         "health_cap_possible?/4: |> D.round(0, :half_up) [:half_up => :down] #2",
         "health_cap_possible?/4: |> D.mult(rules.tax_rate) [mult => div] #2"
       ]},
      {"Below 300 zł the bound is negative, and the last positive() turns it into 0.",
       [
         "health_cap_possible?/4: |> positive() [without |> positive()] #2"
       ]},
      {"Only the payout estimate calls closest/1; the net pay does not.",
       [
         "closest/1: {first, last} = @amounts |> Map.keys() |> Enum.min_max() [without |> Enum.min_max()]",
         "closest/1: {first, last} = @amounts |> Map.keys() |> Enum.min_max() [without |> Map.keys()]",
         "closest/1: year |> max(first) |> min(last) |> fetch!() [without |> fetch!()]",
         "closest/1: year |> max(first) |> min(last) |> fetch!() [without |> min(last)]",
         "closest/1: year |> max(first) |> min(last) |> fetch!() [without |> max(first)]"
       ]}
    ],
    known_gaps: [
      "missing_fields/2: common = [ [without :contract_type]",
      "missing_fields/2: common = [ [without :payout_date]",
      "missing_fields/2: common = [ [without :gross]",
      "missing_fields/2: common = [ [without :employment_active]",
      "missing_fields/2: common = [ [without :single_payment]",
      "missing_fields/2: common = [ [without :standard_pay]",
      "missing_fields/2: required = [ [without :received_on]",
      "missing_fields/2: required = [ [without :applies_from]",
      "missing_fields/2: required = [ [without :tax_residency]",
      "missing_fields/2: required = [ [without :pit2]",
      "missing_fields/2: required = [ [without :pit0]",
      "missing_fields/2: required = [ [without :tax_mode]",
      "missing_fields/2: required = [ [without :preferential]",
      "missing_fields/2: required = [ [without :copyright_costs]",
      "missing_fields/2: required = [ [without :ppk]",
      "missing_fields/2: missing = missing ++ absent(declaration, required) ++ absent(inputs, [:employer_ppk_income]) [without :employer_ppk_income]",
      "missing_fields/2: missing ++ absent(declaration, [:ppk_employee_rate]) [without :ppk_employee_rate]",
      "missing_fields/2: missing ++ absent(declaration, [:request_year]) [without :request_year]",
      "contract_missing/2: absent(declaration, [:employee_costs, :youth_relief]) ++ [without :employee_costs]",
      "contract_missing/2: absent(declaration, [:employee_costs, :youth_relief]) ++ [without :youth_relief]",
      "contract_missing/2: missing = absent(declaration, [:student, :other_employment, :own_employer, :youth_relief]) [without :student]",
      "contract_missing/2: missing = absent(declaration, [:student, :other_employment, :own_employer, :youth_relief]) [without :other_employment]",
      "contract_missing/2: missing = absent(declaration, [:student, :other_employment, :own_employer, :youth_relief]) [without :own_employer]",
      "contract_missing/2: missing = absent(declaration, [:student, :other_employment, :own_employer, :youth_relief]) [without :youth_relief]",
      "contract_missing/2: missing = missing ++ absent(inputs, [:insurance_unchanged]) [without :insurance_unchanged]",
      "contract_missing/2: missing = missing ++ absent(inputs, [:birthday]) [without :birthday]",
      "contract_missing/2: if Map.get(declaration, :student) == true and before_26?(inputs) do [and => or]",
      "contract_missing/2: not is_nil(Map.get(declaration, :student)) and not is_nil(inputs.birthday) and [and => or]",
      "contract_missing/2: not is_nil(Map.get(declaration, :student)) and not is_nil(inputs.birthday) and [and => or] #2",
      "contract_missing/2: (Map.get(declaration, :student) == false or not before_26?(inputs) or [or => and] #2",
      "contract_missing/2: (Map.get(declaration, :student) == false or not before_26?(inputs) or [== => !=]",
      "contract_missing/2: (Map.get(declaration, :student) == false or not before_26?(inputs) or [false => true]",
      "contract_missing/2: (Map.get(declaration, :student) == false or not before_26?(inputs) or [without not]",
      "contract_missing/2: not is_nil(Map.get(declaration, :student_until))) [without not]",
      "contract_missing/2: if status_known? and variant(declaration, inputs) == :uz_social do [and => or]",
      "contract_missing/2: defp contract_missing(declaration, %{contract_type: :uod}), do: absent(declaration, [:own_employer]) [without :own_employer]",
      "youth_missing/2: if inputs.contract_type in [:uop, :uz] and Map.get(declaration, :youth_relief) == :apply do [without :uop]",
      "youth_missing/2: if inputs.contract_type in [:uop, :uz] and Map.get(declaration, :youth_relief) == :apply do [without :uz]",
      "youth_missing/2: absent(inputs, [:birthday]) ++ [without :birthday]",
      "youth_missing/2: if youth_age?(inputs), do: absent(inputs, [:prior_exempt_income]), else: [] [if youth_age?(inputs) => if not]",
      "youth_missing/2: if youth_age?(inputs), do: absent(inputs, [:prior_exempt_income]), else: [] [without :prior_exempt_income]",
      "ppk_date_missing/1: if D.compare(amount, 0) == :gt, do: absent(inputs, [:employer_ppk_date]), else: [] [0 => 1]",
      "declaration_dates/2: nil -> false [false => true]",
      "unsupported_cases/2: |> flag( [without |> flag( not is_nil(inputs.contract_type) and inputs.contract_type not in [:uop, :uz, :uod, :b2b], :contract_type )]",
      "unsupported_cases/2: not is_nil(inputs.contract_type) and inputs.contract_type not in [:uop, :uz, :uod, :b2b], [without not]",
      "declaration_unsupported/3: Map.get(declaration, :preferential) in [ [without :joint_above]",
      "declaration_unsupported/3: Map.get(declaration, :preferential) in [ [without :single_below]",
      "invalid_ppk_date?/1: D.compare(amount, 0) == :gt and [== :gt => != :lt]",
      "invalid_ppk_date?/1: D.compare(amount, 0) == :gt and [0 => 1]",
      "small_civil_payment?/1: D.compare(gross, 0) == :gt and D.compare(gross, 200) != :gt [== :gt => != :lt]",
      "small_civil_payment?/1: D.compare(gross, 0) == :gt and D.compare(gross, 200) != :gt [0 => 1]",
      "ineligible_ppk?/2: variant(declaration, inputs) in [:uod_20, :uz_student, :uz_health]) or [without :uz_student]",
      "ineligible_ppk?/2: variant(declaration, inputs) in [:uod_20, :uz_student, :uz_health]) or [without :uz_health]",
      "ineligible_ppk?/2: D.compare(inputs.employer_ppk_income, 0) == :gt) [0 => 1]",
      "uncertain_ppk_timing?/2: D.compare(income, 0) == :gt and not is_nil(birthday) and [and => or] #2",
      "uncertain_ppk_timing?/2: Map.get(declaration, :youth_relief) == :apply and inputs.contract_type in [:uop, :uz] and [and => or]",
      "uncertain_ppk_timing?/2: Map.get(declaration, :youth_relief) == :apply and inputs.contract_type in [:uop, :uz] and [and => or] #2",
      "uncertain_ppk_timing?/2: Map.get(declaration, :youth_relief) == :apply and inputs.contract_type in [:uop, :uz] and [without :uz]",
      "uncertain_ppk_timing?/2: D.compare(income, 0) == :gt and not is_nil(birthday) and [== :gt => != :lt]",
      "uncertain_ppk_timing?/2: D.compare(income, 0) == :gt and not is_nil(birthday) and [0 => 1]",
      "uncertain_ppk_timing?/2: Date.compare(ppk_date, birthday) != :gt != (Date.compare(date, birthday) != :gt) [!= :gt => == :lt]",
      "uncertain_ppk_timing?/2: Date.compare(ppk_date, birthday) != :gt != (Date.compare(date, birthday) != :gt) [!= :gt => == :lt] #2",
      "variant/2: Map.get(declaration, :other_employment) in [:none, :below_minimum] -> :uz_social [without :below_minimum]",
      "student_exempt?/2: Date.compare(Map.get(declaration, :student_until), inputs.payout_date) != :lt [!= :lt => == :gt]",
      "before_26?/1: not is_nil(birthday_26(inputs)) and not is_nil(inputs.payout_date) and [and => or]",
      "before_26?/1: not is_nil(birthday_26(inputs)) and not is_nil(inputs.payout_date) and [and => or] #2",
      "youth_age?/1: not is_nil(birthday_26(inputs)) and not is_nil(inputs.payout_date) and [and => or] #2",
      "calculate_complete/2: taxable_income = income |> D.sub(exempt) |> D.sub(deductible_social) |> positive() [without |> positive()]",
      "calculate_complete/2: outcome(:unsupported, [], [:exempt_social_allocation]) [without :exempt_social_allocation]",
      "calculate_complete/2: taxable = taxable_income |> D.sub(costs) |> positive() |> D.round(0, :half_up) [without |> positive()]",
      "calculate_complete/2: D.compare(amount, 0) == :lt -> [== :lt => != :gt]",
      "calculate_complete/2: D.compare(amount, 0) == :lt -> [0 => 1]",
      "calculate_complete/2: outcome(:unsupported, [], [:negative_payout]) [without :negative_payout]",
      "calculate_complete/2: result: Map.merge(result, %{variant: variant, youth_relief?: D.compare(exempt, 0) == :gt}) [0 => 1]",
      "exempt_income/3: D.min(income, 85_528 |> D.sub(inputs.prior_exempt_income) |> positive()) [without |> positive()]",
      "uncertain_exempt_allocation?/4: partial? = D.compare(exempt, 0) == :gt and D.compare(exempt, income) == :lt [0 => 1]",
      "uncertain_exempt_allocation?/4: partial? = D.compare(exempt, 0) == :gt and D.compare(exempt, income) == :lt [== :lt => != :lt]",
      "uncertain_exempt_allocation?/4: partial? = D.compare(exempt, 0) == :gt and D.compare(exempt, income) == :lt [== :lt => != :gt]",
      "uncertain_exempt_allocation?/4: D.compare(D.add(inputs.prior_social_base, inputs.gross), limits.pension) == :gt) or [or => and]",
      "uncertain_exempt_allocation?/4: (D.compare(inputs.employer_ppk_income, 0) == :gt or [or => and]",
      "uncertain_exempt_allocation?/4: (D.compare(inputs.employer_ppk_income, 0) == :gt or [0 => 1]",
      "uncertain_exempt_allocation?/4: (variant in [:uop, :uz_social] and [without :uop]",
      "uncertain_exempt_allocation?/4: (variant in [:uop, :uz_social] and [without :uz_social]",
      "uncertain_exempt_allocation?/4: D.compare(D.add(inputs.prior_social_base, inputs.gross), limits.pension) == :gt) or [== :gt => != :lt]",
      "uncertain_exempt_allocation?/4: D.compare(D.add(inputs.prior_social_base, inputs.gross), limits.pension) == :gt) or [add => sub]",
      "uncertain_exempt_allocation?/4: (variant == :uz_social and D.compare(inputs.gross, limits.sickness) == :gt)) [and => or]",
      "uncertain_exempt_allocation?/4: (variant == :uz_social and D.compare(inputs.gross, limits.sickness) == :gt)) [== => !=]",
      "uncertain_exempt_allocation?/4: (variant == :uz_social and D.compare(inputs.gross, limits.sickness) == :gt)) [== :gt => != :gt]",
      "uncertain_exempt_allocation?/4: (variant == :uz_social and D.compare(inputs.gross, limits.sickness) == :gt)) [== :gt => != :lt]",
      "deductible_social/6: D.compare(exempt, 0) == :eq -> social [0 => 1]",
      "costs/6: if D.compare(exempt, 0) == :gt, do: D.min(revenue, fixed), else: fixed [== :gt => != :lt]",
      "costs/6: if D.compare(exempt, 0) == :gt, do: D.min(revenue, fixed), else: fixed [0 => 1]",
      "tax/4: left = amounts.tax_threshold |> D.sub(inputs.prior_taxable_income) |> positive() [without |> positive()]",
      "health_cap_possible?/4: |> positive() [without |> positive()]",
      "health_cap_possible?/4: |> D.round(0, :half_up) [without |> D.round(0, :half_up)]",
      "health_cap_possible?/4: |> D.round(0, :half_up) [0 => 1]",
      "health_cap_possible?/4: D.compare(health, lower_bound) == :gt [== :gt => != :lt]",
      "@tax: tax_threshold: D.new(120_000), [120000 => 120001]",
      "@tax: tax_reduction: D.new(3_600), [3600 => 3601]",
      "@amounts: 2027 => Map.put(@tax, :average_wage, D.new(10_033)) [10033 => 10034]",
      ~s{@advance_of_2021: monthly_tax_reduction: D.new("43.76"), ["43.76" => "43.77"]}
    ]
  }
]
