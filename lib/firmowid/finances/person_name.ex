defmodule Firmowid.Finances.PersonName do
  @moduledoc """
  Compares an employee's name with the name a bank gives the other side of a transfer, whatever
  the word order, letter case and diacritics.
  """

  @partial_similarity 0.9

  @doc "Splits a name into comparable words; `nil` and a blank name have none."
  @spec parts(String.t() | nil) :: [String.t()]
  def parts(nil), do: []

  def parts(name) do
    name
    |> AnyAscii.transliterate()
    |> IO.iodata_to_binary()
    |> String.downcase()
    |> String.split(~r/[^a-z]+/, trim: true)
    |> Enum.reject(&(String.length(&1) == 1))
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc "Ranks how well a name fits the other side's `parts/1`: 2 for the full name, 1 for a part of it, else 0."
  @spec match_rank(String.t() | nil, [String.t()]) :: 0..2
  def match_rank(name, other_parts) do
    parts = parts(name)

    cond do
      parts == [] or other_parts == [] ->
        0

      length(parts) >= 2 and MapSet.subset?(MapSet.new(parts), MapSet.new(other_parts)) ->
        2

      Enum.any?(parts, &(&1 in other_parts)) ->
        1

      true ->
        similarity =
          parts
          |> Enum.join(" ")
          |> Akin.compare(Enum.join(other_parts, " "), algorithms: ["jaro_winkler"])
          |> Map.fetch!(:jaro_winkler)

        if similarity >= @partial_similarity, do: 1, else: 0
    end
  end
end
