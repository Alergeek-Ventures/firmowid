defmodule FirmowidWeb.Development.MarketMakerTest do
  use ExUnit.Case, async: true

  alias FirmowidWeb.Development.MarketMaker

  test "every bet moves the chance towards its side" do
    assert [first, second, third] = chances(no: 20, no: 20, yes: 10)

    assert_in_delta first, 0.435, 0.001
    assert_in_delta second, 0.379, 0.001
    assert_in_delta third, 0.421, 0.001

    # At even chances 100 tokens move the chance to 75% and pay 100 + 100 * log2(0.75 / 0.5).
    assert {0.75, payout} = MarketMaker.bet(0.5, :yes, 100)
    assert_in_delta payout, 158.496, 0.001
  end

  test "the market never pays out over 100 tokens more than it collected" do
    mixed = for n <- 1..200, do: {if(rem(n, 3) == 0, do: :yes, else: :no), rem(n * 7, 40) + 1}

    for bets <- [mixed, List.duplicate({:yes, 25}, 40), List.duplicate({:no, 25}, 40)],
        winner <- [:yes, :no] do
      {_chance, loss} =
        Enum.reduce(bets, {0.5, 0}, fn {side, tokens}, {chance, loss} ->
          {chance, payout} = MarketMaker.bet(chance, side, tokens)
          {chance, loss - tokens + if(side == winner, do: payout, else: 0)}
        end)

      assert loss <= 100.001
    end
  end

  defp chances(bets) do
    bets
    |> Enum.scan({0.5, nil}, fn {side, tokens}, {chance, _payout} ->
      MarketMaker.bet(chance, side, tokens)
    end)
    |> Enum.map(&elem(&1, 0))
  end
end
