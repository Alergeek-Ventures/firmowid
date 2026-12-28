defmodule Firmowid.Invoicing.Matching.Pairing do
  @moduledoc """
  Chooses which transaction the inbox proposes for which invoice, when several fit several: each at
  most once. It only proposes; automatic matching does not ask it.

  The best pairs go first, but that alone can leave an invoice with nothing beside a transaction that
  nobody took: a monthly fee paid late fits the next month's invoice best. So an invoice may be moved
  to another transaction to make room for one that has none. It never gives up its number in the title
  or its exact amount for that, only weaker evidence such as the day.
  """

  alias Firmowid.Invoicing.Matching.Agreement

  @type pair :: {invoice :: struct(), transaction :: struct(), score :: float()}

  @doc """
  The pairs to propose, out of all that fit, given best first. Each invoice gets the best of its
  transactions that no better pair took. One left with none takes a transaction whose invoice can
  move to a free one, directly or by a chain of moves, so that no invoice loses its proposal.
  """
  @spec choose([pair()]) :: [pair()]
  def choose(pairs) do
    held = best_first(pairs)

    placed =
      MapSet.new(held, fn {_transaction_id, {invoice, _transaction, _score}} -> invoice.id end)

    by_invoice = Enum.group_by(pairs, fn {invoice, _transaction, _score} -> invoice.id end)

    {held, _dead_ends} =
      pairs
      |> Enum.map(fn {invoice, _transaction, _score} -> invoice.id end)
      |> Enum.uniq()
      |> Enum.reject(&(&1 in placed))
      |> Enum.reduce({held, MapSet.new()}, fn invoice_id, {held, dead_ends} ->
        case place(by_invoice[invoice_id], held, by_invoice, dead_ends) do
          {:ok, held} -> {held, dead_ends}
          # Nothing reached from these transactions is free, for the invoices that follow neither.
          {:none, seen} -> {held, seen}
        end
      end)

    Map.values(held)
  end

  # The pair of each transaction taken, by the transaction's id.
  defp best_first(pairs) do
    {held, _invoice_ids} =
      Enum.reduce(pairs, {%{}, MapSet.new()}, fn {invoice, transaction, _score} = pair, {held, placed} ->
        if is_map_key(held, transaction.id) or invoice.id in placed,
          do: {held, placed},
          else: {Map.put(held, transaction.id, pair), MapSet.put(placed, invoice.id)}
      end)

    held
  end

  # Gives an invoice the first of its pairs whose transaction is free or can be freed. This is the
  # augmenting path of bipartite matching (Kuhn's algorithm). `seen` holds the transactions already
  # tried, so every one is tried once.
  defp place([], _held, _by_invoice, seen), do: {:none, seen}

  defp place([{_invoice, transaction, _score} = pair | rest], held, by_invoice, seen) do
    if transaction.id in seen do
      place(rest, held, by_invoice, seen)
    else
      case free(transaction, held, by_invoice, MapSet.put(seen, transaction.id)) do
        # Overwrites the pair of the invoice that moved away.
        {:ok, held} -> {:ok, Map.put(held, transaction.id, pair)}
        {:none, seen} -> place(rest, held, by_invoice, seen)
      end
    end
  end

  # Moves the invoice that holds the transaction to another one as good, a free one if there is any.
  defp free(transaction, held, by_invoice, seen) do
    case held[transaction.id] do
      nil ->
        {:ok, held}

      {holder, current, _score} ->
        by_invoice[holder.id]
        |> Enum.filter(fn {_invoice, other, _score} ->
          Agreement.as_good?(holder, current, other)
        end)
        |> Enum.sort_by(fn {_invoice, other, _score} -> is_map_key(held, other.id) end)
        |> place(held, by_invoice, seen)
    end
  end
end
