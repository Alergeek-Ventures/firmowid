defmodule Firmowid.Core.Services.RegisterAddress do
  @moduledoc "Writes an address split into fields by a public register on one line."

  @type parts :: %{
          street: String.t() | nil,
          building: String.t() | nil,
          unit: String.t() | nil,
          town: String.t() | nil,
          postcode: String.t() | nil,
          post_town: String.t() | nil
        }

  @doc "Returns the address on one line, e.g. `ul. Prosta 1/2, 00-001 Warszawa`."
  @spec format(parts()) :: String.t()
  def format(parts) do
    number = [parts.building, parts.unit] |> Enum.reject(&blank?/1) |> Enum.join("/")
    # A village without streets numbers its buildings within the village.
    street = if blank?(parts.street), do: parts.town, else: parts.street
    post_town = if blank?(parts.post_town), do: parts.town, else: parts.post_town

    Enum.map_join([[street, number], [parts.postcode, post_town]], ", ", fn words ->
      words |> Enum.reject(&blank?/1) |> Enum.join(" ")
    end)
  end

  defp blank?(value), do: value in [nil, ""]
end
