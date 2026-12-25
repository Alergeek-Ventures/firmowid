defmodule Firmowid.Payroll.PayoutCalculationGoldenTest do
  @moduledoc """
  Net pay of made-up employees, kept in `fixtures/payouts.txt` so that any change of an amount or
  of a refusal shows in review. See `Firmowid.Test.Support.Golden`.
  """
  use ExUnit.Case, async: true

  import Firmowid.Test.Support.Golden

  alias Firmowid.Payroll.PayoutCalculation

  @employment_declaration %{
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
  }

  @civil_declaration Map.merge(@employment_declaration, %{
                       pit2: :none,
                       student: false,
                       other_employment: :none,
                       own_employer: false,
                       sickness: true
                     })

  @employment %{
    contract_type: :uop,
    payout_date: ~D[2026-02-10],
    gross: 10_000,
    employment_active: true,
    single_payment: true,
    standard_pay: true,
    prior_taxable_income: 0,
    prior_social_base: 0,
    prior_exempt_income: 0,
    employer_ppk_income: 0,
    birthday: ~D[1990-05-05]
  }

  @mandate Map.merge(@employment, %{contract_type: :uz, gross: 5_000, insurance_unchanged: true})

  # A case is a contract with what its declaration and its inputs change.
  @cases [
    {"employment", %{}, %{}},
    {"employment", %{}, %{gross: 6_000}},
    {"employment", %{}, %{gross: 25_000}},
    {"employment", %{}, %{gross: 1_300}},
    {"employment", %{pit2: :none}, %{}},
    {"employment", %{pit2: :one_twenty_fourth}, %{}},
    {"employment", %{pit2: :one_thirty_sixth}, %{}},
    {"employment", %{employee_costs: :elevated}, %{}},
    {"employment", %{employee_costs: :none}, %{}},
    {"employment", %{tax_mode: :higher}, %{}},
    {"employment", %{tax_mode: :no_advance, request_year: 2026}, %{}},
    {"employment", %{pit0: :family}, %{}},
    {"employment", %{applies_from: ~D[2026-03-01]}, %{}},
    {"employment", %{}, %{prior_taxable_income: 118_000}},
    {"employment", %{}, %{prior_social_base: 280_000}},
    {"employment", %{}, %{prior_social_base: 290_000}},
    {"employment", %{}, %{payout_date: ~D[2027-01-10]}},
    {"employment", %{ppk: :participant, ppk_employee_rate: 2},
     %{employer_ppk_income: 150, employer_ppk_date: ~D[2026-02-10]}},
    {"employment", %{ppk: :participant, ppk_employee_rate: 1}, %{}},
    {"employment", %{youth_relief: :apply}, %{birthday: ~D[2003-03-01]}},
    {"employment", %{youth_relief: :apply},
     %{birthday: ~D[2003-03-01], prior_exempt_income: 80_000}},
    {"employment", %{youth_relief: :apply},
     %{birthday: ~D[2003-03-01], prior_exempt_income: 85_528}},
    {"employment", %{youth_relief: :apply}, %{birthday: ~D[2000-02-10]}},
    {"employment", %{youth_relief: :apply}, %{birthday: ~D[2000-02-09]}},
    {"employment", %{youth_relief: :apply},
     %{birthday: ~D[2000-02-05], employer_ppk_income: 150, employer_ppk_date: ~D[2026-02-04]}},
    {"mandate", %{}, %{}},
    {"mandate", %{}, %{gross: 30_000}},
    {"mandate", %{}, %{gross: 200}},
    {"mandate", %{sickness: false}, %{}},
    {"mandate", %{sickness: nil}, %{prior_social_base: nil}},
    {"mandate", %{other_employment: :at_least_minimum}, %{}},
    {"mandate", %{other_employment: :other}, %{}},
    {"mandate", %{student: true, student_until: ~D[2026-09-30]}, %{birthday: ~D[2003-03-01]}},
    {"mandate", %{student: true, student_until: ~D[2026-09-30]}, %{birthday: ~D[1999-03-01]}},
    {"mandate", %{student: true, student_until: ~D[2026-01-31]}, %{birthday: ~D[2003-03-01]}},
    {"mandate", %{student: true}, %{birthday: ~D[2003-03-01]}},
    {"mandate", %{student: false, student_until: ~D[2026-09-30]}, %{birthday: ~D[2003-03-01]}},
    {"mandate", %{student: true, student_until: ~D[2026-09-30], youth_relief: :apply},
     %{birthday: ~D[2003-03-01]}},
    {"mandate", %{}, %{contract_type: :uod}},
    {"mandate", %{ppk: :participant, ppk_employee_rate: 2}, %{contract_type: :uod}},
    {"employment", %{}, %{contract_type: :b2b}}
  ]

  test "payouts are the ones in fixtures/payouts.txt" do
    @cases
    |> Enum.map(&render/1)
    |> assert_golden(Path.join(__DIR__, "fixtures/payouts.txt"))
  end

  defp render({contract, declared, given}) do
    {declaration, inputs} =
      if contract == "mandate",
        do: {@civil_declaration, @mandate},
        else: {@employment_declaration, @employment}

    outcome =
      PayoutCalculation.calculate(
        decimals(Map.merge(declaration, declared)),
        decimals(Map.merge(inputs, given))
      )

    lines = outcome |> Map.delete(:result) |> Map.merge(outcome.result || %{}) |> lines()

    {Enum.join([contract | lines(declared) ++ lines(given)], ", "), lines}
  end

  defp decimals(map) do
    Map.new(map, fn
      {:request_year, year} -> {:request_year, year}
      {key, amount} when is_integer(amount) -> {key, Decimal.new(amount)}
      other -> other
    end)
  end

  defp lines(map),
    do: map |> Enum.sort() |> Enum.map(fn {key, value} -> "#{key} #{text(value)}" end)

  defp text(%Money{} = money), do: money |> Money.to_decimal() |> Decimal.to_string(:normal)

  defp text(list) when is_list(list),
    do: if(list == [], do: "nothing", else: Enum.join(list, " and "))

  defp text(nil), do: "unknown"
  defp text(value), do: to_string(value)
end
