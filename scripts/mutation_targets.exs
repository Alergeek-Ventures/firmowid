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
    level: 99.0,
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
      # The payout is refused either way; only what is named beside that refusal differs.
      "student_exempt?/2: Date.compare(Map.get(declaration, :student_until), inputs.payout_date) != :lt [!= :lt => == :gt]",
      # A few grosz below 0 at most, which the next positive() turns into 0.
      "calculate_complete/2: taxable_income = income |> D.sub(exempt) |> D.sub(deductible_social) |> positive() [without |> positive()]",
      # Only a month with at most a few grosz of pay gets here; the costs shown differ, the tax does not.
      "costs/6: if D.compare(exempt, 0) == :gt, do: D.min(revenue, fixed), else: fixed [== :gt => != :lt]",
      "costs/6: if D.compare(exempt, 0) == :gt, do: D.min(revenue, fixed), else: fixed [0 => 1]"
    ]
  }
]
