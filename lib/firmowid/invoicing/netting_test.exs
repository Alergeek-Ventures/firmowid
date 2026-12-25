defmodule Firmowid.Invoicing.NettingTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Firmowid.Invoicing.Netting

  test "takes the smallest debt off a circle of three and off a mutual pair" do
    circle = [{"A", "B", 100}, {"B", "C", 70}, {"C", "A", 120}]
    mutual = [{"D", "E", 30}, {"E", "D", 50}]

    assert Netting.cancel(circle ++ mutual) == %{
             cycles: [
               %{path: ["A", "B", "C", "A"], amount: 70},
               %{path: ["D", "E", "D"], amount: 30}
             ],
             debts: %{{"A", "B"} => 30, {"C", "A"} => 50, {"E", "D"} => 20}
           }
  end

  property "removes only circular debt and leaves every balance unchanged" do
    check all(debts <- list_of(debt(), max_length: 40)) do
      before =
        Enum.reduce(debts, %{}, fn {d, c, amount}, all ->
          Map.update(all, {d, c}, amount, &(&1 + amount))
        end)

      %{cycles: cycles, debts: remaining} = Netting.cancel(debts)

      # Taking the cycles off the debts one by one gives exactly what is left.
      assert Enum.reduce(cycles, before, &take_off/2) == remaining
      assert balances(remaining) == balances(before)
      assert acyclic?(remaining)
    end
  end

  defp debt do
    # Small amounts, so that several debts of one cycle are often equally small.
    {integer(1..8), integer(1..8), integer(1..5)}
    |> tuple()
    |> filter(fn {debtor, creditor, _amount} -> debtor != creditor end)
  end

  defp take_off(%{path: path, amount: amount}, debts) do
    assert hd(path) == List.last(path)

    path
    |> Enum.zip(tl(path))
    |> Enum.reduce(debts, fn pair, debts ->
      case Map.fetch!(debts, pair) do
        ^amount -> Map.delete(debts, pair)
        debt when debt > amount -> Map.put(debts, pair, debt - amount)
      end
    end)
  end

  # Firms whose debts and receivables are equal are left out: they may have no debt left.
  defp balances(debts) do
    debts
    |> Enum.flat_map(fn {{debtor, creditor}, amount} ->
      [{debtor, -amount}, {creditor, amount}]
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {firm, amounts} -> {firm, Enum.sum(amounts)} end)
    |> Map.reject(fn {_firm, balance} -> balance == 0 end)
  end

  defp acyclic?(debts) do
    graph = :digraph.new()

    for {{debtor, creditor}, _amount} <- debts do
      :digraph.add_vertex(graph, debtor)
      :digraph.add_vertex(graph, creditor)
      :digraph.add_edge(graph, debtor, creditor)
    end

    acyclic? = :digraph_utils.is_acyclic(graph)
    :digraph.delete(graph)
    acyclic?
  end
end
