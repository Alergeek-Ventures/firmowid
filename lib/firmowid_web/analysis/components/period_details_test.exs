defmodule FirmowidWeb.Analysis.Components.PeriodDetailsTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias FirmowidWeb.Analysis.Components.PeriodDetails

  defp month(date, income, result),
    do: %{month: date, totals: %{total_income: Decimal.new(income), net_profit: Decimal.new(result)}}

  defp cost(category, amount, date),
    do: %{
      side: :expenses,
      category: category,
      suggestion: nil,
      amount: Decimal.new(amount),
      average: nil,
      months: %{date => Decimal.new(amount)},
      entries: []
    }

  describe "story_of/2" do
    test "shows the three largest costs, the rest and what stayed, adding up to 100" do
      january = ~D[2026-01-01]

      story =
        PeriodDetails.story_of(
          [month(january, 1000, 230)],
          [
            cost(:payroll, 380, january),
            cost(:subcontractors, 190, january),
            cost(:software, 110, january),
            cost(:premises, 50, january),
            cost(:fees, 40, january)
          ]
        )

      assert story.kept == 23
      assert story.spent == 77

      assert Enum.map(story.segments, & &1.tone) == [
               {:expenses, 0},
               {:expenses, 1},
               {:expenses, 2},
               {:expenses, 4},
               :kept
             ]

      assert story.segments |> Enum.map(& &1.per_100) |> Enum.sum() == 100
    end

    test "after a loss tells what went out and keeps no part that stayed" do
      january = ~D[2026-01-01]

      story =
        PeriodDetails.story_of([month(january, 1000, -120)], [cost(:payroll, 1120, january)])

      assert story.kept == nil
      assert story.spent == 112
      refute Enum.any?(story.segments, &(&1.tone == :kept))
    end

    test "has nothing to show without income or costs" do
      january = ~D[2026-01-01]

      assert PeriodDetails.story_of([month(january, 0, -100)], [cost(:payroll, 100, january)]) ==
               nil

      assert PeriodDetails.story_of([month(january, 1000, 1000)], []) == nil
    end
  end
end
