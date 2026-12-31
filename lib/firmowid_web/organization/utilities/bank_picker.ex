defmodule FirmowidWeb.Organization.Utilities.BankPicker do
  @moduledoc """
  Which banks a bank picker shows, in registration and in a company's first steps.
  """
  alias Firmowid.Finances.Institution

  # How the GoCardless IDs of the banks most Polish companies use start, in the order they show.
  # A bank keeps its ID when it changes its name, as Santander did when it became Erste.
  # GoCardless's mock bank, listed only in development, leads them.
  @popular_ids [
    "SANDBOXFINANCE_",
    "PKO_",
    "MBANK_",
    "ING_",
    "SANTANDER_",
    "PEKAO_",
    "BANK_MILLENNIUM_",
    "ALIOR_"
  ]
  @shown 10

  @doc """
  The first banks whose name or ID contains `query`, the popular ones before the rest, which keep
  GoCardless's order. The ID finds a bank by the name it had before.
  """
  @spec visible([Institution.t()], String.t()) :: [
          Institution.t()
        ]
  def visible(institutions, query) do
    query = query |> String.trim() |> String.downcase()

    institutions
    |> Enum.filter(&(matches?(&1.name, query) or matches?(&1.id, query)))
    |> Enum.sort_by(&popularity(&1.id))
    |> Enum.take(@shown)
  end

  defp matches?(text, query), do: text |> String.downcase() |> String.contains?(query)

  defp popularity(id), do: Enum.find_index(@popular_ids, &String.starts_with?(id, &1)) || length(@popular_ids)
end
