defmodule Firmowid.Timetracker.ApportionMinutesTest do
  use ExUnit.Case, async: true

  alias Firmowid.Timetracker

  defp minutes(durations),
    do: durations |> Enum.map(&%{duration: &1}) |> Timetracker.apportion_minutes() |> Enum.map(& &1.minutes)

  test "the missing minutes go to the tasks with the largest cut-off seconds" do
    # 10:50 + 5:40 + 3:35 + 0:10 is 20:15; cut down the tasks give 18.
    assert minutes([650, 340, 215, 10]) == [11, 6, 3, 0]
    assert minutes([3600, 1800]) == [60, 30]
    assert minutes([]) == []
  end

  test "tasks add up to the exact total cut down to minutes, each within a minute of its time" do
    many_short = List.duplicate(59, 90)
    mixed = for n <- 1..70, do: rem(n * 7919, 9000)

    for durations <- [many_short, mixed, [45], [30, 30], [59, 0]] do
      minutes = minutes(durations)

      assert Enum.sum(minutes) == div(Enum.sum(durations), 60)

      for {minutes, duration} <- Enum.zip(minutes, durations),
          do: assert(abs(minutes * 60 - duration) < 60)
    end
  end
end
