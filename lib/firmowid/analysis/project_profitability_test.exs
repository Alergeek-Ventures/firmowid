defmodule Firmowid.Analysis.ProjectProfitabilityTest do
  use ExUnit.Case, async: true

  alias Firmowid.Analysis.CategoryTotals
  alias Firmowid.Analysis.ProjectProfitability

  @month ~D[2026-11-01]

  test "an AI invoice moved from company costs to projects changes their results, not the company's" do
    before = annual([%{kind: :company}])
    moved = annual([project_tag("acme", 45), project_tag("beta", 15)])

    assert net_profits(before) == ["9400.00", "3400.00"]
    assert net_profits(moved) == ["9100.00", "3700.00"]

    # Nothing is left outside the projects, so their results add up to the company's 12800.
    assert Decimal.equal?(before.residual.net_profit, 0)
    assert Decimal.equal?(moved.residual.net_profit, 0)

    # The people's equal hours still share the company's costs equally.
    assert Enum.map(before.projects, &Decimal.to_string(&1.company_share)) == [
             "2600.00",
             "2600.00"
           ]

    assert Enum.map(moved.projects, &Decimal.to_string(&1.company_share)) == [
             "2000.00",
             "2000.00"
           ]
  end

  defp annual(ai_invoice_tags) do
    totals =
      CategoryTotals.aggregate([
        {Decimal.new(24_000), [project_tag("acme")]},
        {Decimal.new(-12_000), [project_tag("acme")]},
        {Decimal.new(15_000), [project_tag("beta")]},
        {Decimal.new(-9000), [project_tag("beta")]},
        {Decimal.new(-4000), [%{kind: :company}]},
        {Decimal.new(-1200), ai_invoice_tags}
      ])

    tracked =
      for id <- ["acme", "beta"],
          do: %{key: {:project, id}, name: id, color: "#0F766E", seconds: 360_000}

    ProjectProfitability.from_year_summary(%{months: [%{month: @month, totals: totals}]}, %{
      @month => tracked
    }).annual
  end

  defp net_profits(annual), do: Enum.map(annual.projects, &Decimal.to_string(&1.net_profit))

  defp project_tag(id, weight \\ 1) do
    %{
      kind: :project,
      tag_definition_id: id,
      weight: Decimal.new(weight),
      tag_definition: %{name: id, color: "#0F766E", overhead: false}
    }
  end
end
