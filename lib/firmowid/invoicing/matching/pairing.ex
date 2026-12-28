defmodule Firmowid.Invoicing.Matching.Pairing do
  @moduledoc """
  Chooses which transaction the inbox proposes for which invoice, when several fit several: each at
  most once. It only proposes; automatic matching does not ask it.
  """

  @type pair :: {invoice :: struct(), transaction :: struct(), score :: float()}

  @doc """
  The pairs to propose, out of all that fit, given best first. Each invoice gets the best of its
  transactions that no better pair took.
  """
  @spec choose([pair()]) :: [pair()]
  def choose(pairs) do
    pairs |> best_first() |> Map.values()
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
end
