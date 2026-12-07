defmodule Firmowid.Invoicing.TaxId do
  @moduledoc """
  Utilities for canonical tax identifier normalization.
  """

  @doc """
  Normalizes a tax identifier by uppercasing it and removing non-alphanumeric
  characters.
  """
  @spec normalize(String.t() | nil) :: String.t() | nil
  def normalize(nil), do: nil

  def normalize(value) do
    value
    |> to_string()
    |> String.replace(~r/[^\p{N}A-Za-z]/u, "")
    |> String.upcase()
    |> case do
      "" -> nil
      normalized -> normalized
    end
  end

  @internal_id_regex ~r/^[1-9]((\d[1-9])|([1-9]\d))\d{7}-\d{5}$/

  @doc """
  Whether an internal ID of a unit within a Polish company or municipality (FA(3) `IDWew`) has its
  format: a valid NIP, a dash and five digits, e.g. `1234563218-00001`.
  """
  @spec valid_internal_id?(String.t()) :: boolean()
  def valid_internal_id?(internal_id) when is_binary(internal_id) do
    Regex.match?(@internal_id_regex, internal_id) and
      internal_id |> String.slice(0, 10) |> Firmowid.Core.Nip.valid?()
  end
end
