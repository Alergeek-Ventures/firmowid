defmodule Firmowid.MutualCreditSimulation do
  @moduledoc """
  Simulates mutual credit between made-up firms and prints a Markdown table.

  Research only: no application code calls this script and it reads no real data.
  Run it with `elixir scripts/mutual_credit_simulation.exs`; the output is the
  same on every run with the same Elixir and OTP versions.

  50 firms owe each other money for a year. Every month:

    1. Debts that form a cycle (A owes B, B owes C, C owes A) are reduced by the
       smallest of them, until no cycle is left.
    2. What is left is paid in "wid", a unit worth PLN 1 that exists only as
       balances in a shared ledger. A payment moves wid from the buyer to the
       supplier, so all balances always add up to zero. A buyer may go below zero
       down to a limit, a percentage of its sales in the simulated year.
    3. The rest counts as paid by bank transfer.

  Each row of the table is the median of 20 random networks. The rows of one
  network share the same debts and differ only in the limit; with a limit of 0%
  nobody can issue wid, so that row shows cancelling cycles alone.

  Columns: the share of the year's debt cancelled in cycles and paid in wid, the
  share of debt paid in wid in the first and the last month, circulation (wid
  paid in the year divided by the average month-end sum of positive balances),
  and the loss if the firm with the deepest negative balance failed at year end,
  in PLN and as a share of all positive balances.

  All amounts are integers in grosze.
  """

  @firms 1..50
  @months 12
  @seeds 1..20
  @networks [{"dense (6 suppliers)", 6}, {"sparse (1 supplier)", 1}]
  @limit_percents [0, 2, 10]
  @min_debt 100_000
  @max_debt 1_000_000

  def run do
    IO.puts("""
    | Network | Limit, % of sales | Cleared | Paid in wid | Wid, month 1 | Wid, month 12 | Circulation | Loss, PLN | Loss, % of positive balances |
    | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |\
    """)

    for {name, suppliers} <- @networks do
      networks = Enum.map(@seeds, &generate_network(&1, suppliers))

      for percent <- @limit_percents do
        results = Enum.map(networks, &simulate_year(&1, percent))
        IO.puts(table_row(name, percent, results))
      end
    end
  end

  # Clearing does not depend on the limit, so it is done once per network.
  defp generate_network(seed, suppliers) do
    :rand.seed(:exsss, {seed, suppliers, 0})

    pairs =
      for buyer <- @firms,
          supplier <- Enum.take_random(Enum.reject(@firms, &(&1 == buyer)), suppliers),
          do: {buyer, supplier}

    months =
      for _month <- 1..@months do
        debts = Map.new(pairs, &{&1, Enum.random(@min_debt..@max_debt)})
        {debts, clear_cycles(debts)}
      end

    sales =
      for {debts, _uncleared} <- months, {{_buyer, supplier}, amount} <- debts, reduce: %{} do
        sales -> Map.update(sales, supplier, amount, &(&1 + amount))
      end

    %{months: months, sales: sales}
  end

  defp clear_cycles(debts) do
    case find_cycle(debts) do
      nil ->
        debts

      cycle ->
        smallest = cycle |> Enum.map(&Map.fetch!(debts, &1)) |> Enum.min()
        cycle |> Enum.reduce(debts, &reduce_debt(&2, &1, smallest)) |> clear_cycles()
    end
  end

  defp find_cycle(debts) do
    creditors =
      debts |> Map.keys() |> Enum.sort() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    case visit_all(@firms, [], creditors, MapSet.new()) do
      {:cycle, cycle} -> cycle
      {:no_cycle, _visited} -> nil
    end
  end

  defp visit_all(firms, path, creditors, visited) do
    Enum.reduce_while(firms, {:no_cycle, visited}, fn firm, {:no_cycle, visited} ->
      case visit(firm, path, creditors, visited) do
        {:cycle, cycle} -> {:halt, {:cycle, cycle}}
        {:no_cycle, visited} -> {:cont, {:no_cycle, visited}}
      end
    end)
  end

  # `path` holds the firms from the current one back to the start of the search;
  # `visited` holds the firms from which no cycle can be reached.
  defp visit(firm, path, creditors, visited) do
    cond do
      firm in path ->
        since_firm = Enum.take_while(path, &(&1 != firm))
        firms = [firm | Enum.reverse([firm | since_firm])]
        {:cycle, firms |> Enum.chunk_every(2, 1, :discard) |> Enum.map(&List.to_tuple/1)}

      firm in visited ->
        {:no_cycle, visited}

      true ->
        with {:no_cycle, visited} <-
               visit_all(Map.get(creditors, firm, []), [firm | path], creditors, visited) do
          {:no_cycle, MapSet.put(visited, firm)}
        end
    end
  end

  defp reduce_debt(debts, pair, amount) do
    case Map.fetch!(debts, pair) - amount do
      0 -> Map.delete(debts, pair)
      left -> Map.put(debts, pair, left)
    end
  end

  defp simulate_year(network, percent) do
    limits = Map.new(@firms, &{&1, div(Map.get(network.sales, &1, 0) * percent, 100)})

    zero_balances = Map.new(@firms, &{&1, 0})

    {months, balances} =
      Enum.map_reduce(network.months, zero_balances, fn {debts, uncleared}, old_balances ->
        {unpaid, new_balances} = settle(uncleared, old_balances, limits)
        check_debts!(debts, uncleared, unpaid)
        check_ledger!(debts, unpaid, old_balances, new_balances, limits)

        month = %{
          debt: total(debts),
          cleared: total(debts) - total(uncleared),
          wid: total(uncleared) - total(unpaid),
          credits: credits(new_balances)
        }

        {month, new_balances}
      end)

    debt = sum(months, :debt)
    wid = sum(months, :wid)
    year = %{cleared: percentage(sum(months, :cleared), debt)}

    if percent == 0 do
      year
    else
      loss = -Enum.min(Map.values(balances))

      Map.merge(year, %{
        wid: percentage(wid, debt),
        first_month: wid_percentage(List.first(months)),
        last_month: wid_percentage(List.last(months)),
        circulation: wid * @months / sum(months, :credits),
        loss: loss / 100,
        loss_share: percentage(loss, credits(balances))
      })
    end
  end

  # Every payment can let its receiver pay more, so passes repeat until nothing moves.
  defp settle(debts, balances, limits) do
    case debts |> Enum.sort() |> Enum.reduce({debts, balances}, &pay(&1, &2, limits)) do
      {^debts, balances} -> {debts, balances}
      {debts, balances} -> settle(debts, balances, limits)
    end
  end

  defp pay({{buyer, supplier} = pair, debt}, {debts, balances}, limits) do
    case min(debt, balances[buyer] + limits[buyer]) do
      0 ->
        {debts, balances}

      amount ->
        {:ok, balances} = transfer(balances, limits, buyer, supplier, amount)
        {reduce_debt(debts, pair, amount), balances}
    end
  end

  defp transfer(balances, limits, from, to, amount) do
    if balances[from] - amount < -limits[from] do
      {:error, :limit}
    else
      {:ok, balances |> Map.update!(from, &(&1 - amount)) |> Map.update!(to, &(&1 + amount))}
    end
  end

  # An overpaid debt would keep every net position, so the ledger check cannot see it.
  defp check_debts!(debts, uncleared, unpaid) do
    for {pair, amount} <- unpaid, amount <= 0 or amount > uncleared[pair] do
      raise "a debt was overpaid or grew in settlement"
    end

    for {pair, amount} <- uncleared, amount <= 0 or amount > debts[pair] do
      raise "a debt was overpaid or grew in clearing"
    end
  end

  defp check_ledger!(debts, unpaid, old_balances, new_balances, limits) do
    if total(new_balances) != 0 do
      raise "balances do not add up to zero"
    end

    before = net_positions(debts)
    later = net_positions(unpaid)

    for firm <- @firms do
      if new_balances[firm] < -limits[firm] do
        raise "firm #{firm} is below its limit"
      end

      if before[firm] != later[firm] + new_balances[firm] - old_balances[firm] do
        raise "settlement changed the net position of firm #{firm}"
      end
    end
  end

  defp net_positions(debts) do
    Enum.reduce(debts, Map.new(@firms, &{&1, 0}), fn {{buyer, supplier}, amount}, positions ->
      positions |> Map.update!(buyer, &(&1 - amount)) |> Map.update!(supplier, &(&1 + amount))
    end)
  end

  defp total(amounts), do: amounts |> Map.values() |> Enum.sum()

  defp credits(balances), do: balances |> Map.values() |> Enum.filter(&(&1 > 0)) |> Enum.sum()

  defp sum(months, key), do: months |> Enum.map(&Map.fetch!(&1, key)) |> Enum.sum()

  defp wid_percentage(month), do: percentage(month.wid, month.debt)

  defp percentage(part, whole), do: 100 * part / whole

  defp table_row(name, percent, results) do
    cells = [
      name,
      "#{percent}%",
      cell(results, :cleared, 1, "%"),
      cell(results, :wid, 1, "%"),
      cell(results, :first_month, 1, "%"),
      cell(results, :last_month, 1, "%"),
      cell(results, :circulation, 1, ""),
      cell(results, :loss, 0, ""),
      cell(results, :loss_share, 1, "%")
    ]

    "| #{Enum.join(cells, " | ")} |"
  end

  # Rows with a limit of 0% have no wid results.
  defp cell(results, key, decimals, unit) do
    values = for %{^key => value} <- results, do: value

    if values == [] do
      "–"
    else
      :erlang.float_to_binary(median(values), decimals: decimals) <> unit
    end
  end

  defp median(values) do
    sorted = Enum.sort(values)
    count = length(sorted)
    (Enum.at(sorted, div(count - 1, 2)) + Enum.at(sorted, div(count, 2))) / 2
  end
end

Firmowid.MutualCreditSimulation.run()
