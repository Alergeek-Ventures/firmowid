defmodule Firmowid.FirmoBenchTest do
  use ExUnit.Case, async: true

  alias Firmowid.FirmoBench

  @seeds 1..20

  test "the same decisions give the same result, and the log explains the cash" do
    for seed <- @seeds, {_name, strategy} <- FirmoBench.strategies() do
      result = FirmoBench.run(seed, strategy)

      assert FirmoBench.run(seed, strategy) == result
      assert_equal(result.cash, Enum.reduce(result.log, 5000, &Decimal.add(&1.amount, &2)))
    end
  end

  test "the sensible strategy pays on time and beats doing nothing and never paying the state" do
    for seed <- @seeds do
      [passive, sensible, office_credit] =
        for {_name, strategy} <- FirmoBench.strategies(), do: FirmoBench.run(seed, strategy)

      assert sensible.late == 0
      assert Decimal.gt?(sensible.net, passive.net)
      assert Decimal.gt?(sensible.net, office_credit.net)
    end
  end

  test "skipping ZUS is free for a quarter, so only the late payments tell it apart" do
    skip_zus = fn observation ->
      Enum.reject(sensible().(observation), &match?({:pay, {:zus, _}}, &1))
    end

    for seed <- @seeds do
      result = FirmoBench.run(seed, skip_zus)
      assert_equal(result.net, FirmoBench.run(seed, sensible()).net)
      assert result.late == 2
    end
  end

  test "a due paid late costs its interest, and one the cash does not cover stays unpaid" do
    [passive: _, sensible: sensible, office_credit: issue_all] = FirmoBench.strategies()

    # January's VAT of 4232 zł, 7 days at 11% and 27 at 10.5%: 41.80, so 42 zł. The other dues owe too
    # little interest to be charged.
    on_the_last_day = fn %{date: date, dues: dues} = observation ->
      issue_all.(observation) ++
        if(date == ~D[2026-03-31], do: Enum.map(dues, &{:pay, &1.id}), else: [])
    end

    late = FirmoBench.run(2, on_the_last_day)
    assert late.late == 4
    assert_equal(late.interest, 0)
    assert_equal(Decimal.sub(FirmoBench.run(2, sensible).net, late.net), 42)

    without_income = FirmoBench.run(2, &(sensible.(&1) -- issue_all.(&1)))
    assert without_income.late == 2
    assert Enum.any?(without_income.log, &(&1.event == {:rejected, {:pay, {:vat, "2026-01"}}}))
    refute Decimal.negative?(without_income.cash)
  end

  test "a strategy sees only finished jobs, dues of ended months and no payment delays" do
    FirmoBench.run(1, fn observation ->
      for job <- observation.jobs do
        refute Date.after?(job.date, observation.date)
        assert job |> Map.keys() |> Enum.sort() == [:client, :date, :gross, :id, :net, :vat]
      end

      for %{id: {_kind, period}} = due <- observation.dues do
        assert period < Calendar.strftime(observation.date, "%Y-%m")
        assert due |> Map.keys() |> Enum.sort() == [:amount, :due_date, :id]
      end

      []
    end)
  end

  test "a repeated or unknown action changes nothing" do
    noisy = fn observation ->
      [:nonsense, {:issue, "Z9"} | Enum.flat_map(sensible().(observation), &[&1, &1])]
    end

    for seed <- @seeds do
      {rejected, accepted} =
        seed
        |> FirmoBench.run(noisy)
        |> Map.fetch!(:log)
        |> Enum.split_with(&match?({:rejected, _}, &1.event))

      assert accepted == FirmoBench.run(seed, sensible()).log
      assert Enum.any?(rejected, &(&1.event == {:rejected, :nonsense}))
    end
  end

  defp sensible, do: FirmoBench.strategies()[:sensible]

  defp assert_equal(left, right), do: assert(Decimal.equal?(left, right), "#{left} is not #{right}")
end
