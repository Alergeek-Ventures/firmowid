defmodule Firmowid.Invoicing.Netting do
  @moduledoc """
  Cancels debts that run in a circle, without any transfer.

  When A owes B, B owes C and C owes A, the smallest of the three amounts can be taken off
  each debt: every firm then owes less and is owed less by the same amount, so its balance
  stays the same. Two firms that owe each other are a circle of two.

  A proof of concept on plain data: it reads no invoices and settles nothing.
  """

  @type firm :: integer() | String.t()
  @type cycle :: %{path: [firm(), ...], amount: pos_integer()}

  @doc """
  Cancels circular debts until none is left.

  Takes `{debtor, creditor, amount}` debts between two different firms, in one currency and
  with positive integer amounts; anything else raises. Repeated pairs are summed. Returns the cancelled cycles, each path starting and ending with
  the same firm, and the debts that remain.

  The cycles are taken greedily, so another order may cancel more. Among equally short
  cycles `:digraph` decides which goes first.
  """
  @spec cancel([{firm(), firm(), pos_integer()}]) :: %{
          cycles: [cycle()],
          debts: %{{firm(), firm()} => pos_integer()}
        }
  def cancel(debts) do
    debts = debts |> total_by_pair() |> Enum.sort()

    firms =
      debts
      |> Enum.flat_map(fn {{debtor, creditor}, _amount} -> [debtor, creditor] end)
      |> Enum.uniq()

    # Backed by ETS tables, which are not garbage collected.
    graph = :digraph.new()

    try do
      Enum.each(firms, &:digraph.add_vertex(graph, &1))
      Enum.each(debts, fn {pair, amount} -> put_debt(graph, pair, amount) end)

      # One pass is enough: cancelling only removes debts, so a firm left without a cycle
      # never gets one again.
      cycles = firms |> Enum.sort() |> Enum.flat_map(&cancel_through(graph, &1))

      %{cycles: cycles, debts: remaining(graph)}
    after
      :digraph.delete(graph)
    end
  end

  defp total_by_pair(debts) do
    Enum.reduce(debts, %{}, fn {debtor, creditor, amount}, totals
                               when debtor != creditor and is_integer(amount) and amount > 0 ->
      Map.update(totals, {debtor, creditor}, amount, &(&1 + amount))
    end)
  end

  defp cancel_through(graph, firm) do
    case :digraph.get_short_cycle(graph, firm) do
      false -> []
      path -> [cancel_cycle(graph, path) | cancel_through(graph, firm)]
    end
  end

  defp cancel_cycle(graph, path) do
    debts = path |> Enum.zip(tl(path)) |> Enum.map(&{&1, debt(graph, &1)})
    amount = debts |> Enum.map(&elem(&1, 1)) |> Enum.min()

    Enum.each(debts, fn
      {pair, ^amount} -> :digraph.del_edge(graph, pair)
      {pair, debt} -> put_debt(graph, pair, debt - amount)
    end)

    %{path: path, amount: amount}
  end

  # The pair is the edge's id, so putting a debt again replaces its amount.
  defp put_debt(graph, {debtor, creditor} = pair, amount), do: :digraph.add_edge(graph, pair, debtor, creditor, amount)

  defp debt(graph, pair) do
    {^pair, _debtor, _creditor, amount} = :digraph.edge(graph, pair)
    amount
  end

  defp remaining(graph), do: Map.new(:digraph.edges(graph), &{&1, debt(graph, &1)})
end
