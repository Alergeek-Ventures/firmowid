defmodule Firmowid.Invoicing.IdentifierNormalization do
  @moduledoc """
  Canonical runtime normalization for invoice/counterparty identifiers.
  """

  alias Firmowid.Core.Pesel
  alias Firmowid.Invoicing.TaxId

  @doc """
  Normalizes tax identifiers for matching and storage comparisons.
  """
  @spec normalize_tax_id(String.t() | nil) :: String.t() | nil
  def normalize_tax_id(value), do: TaxId.normalize(value)

  @doc """
  Normalizes a tax identifier issued in `country`. A Polish NIP loses the PL prefix
  invoices often carry, so `PL1234567890` and `123-456-78-90` compare equal.
  """
  @spec normalize_tax_id(String.t() | nil, String.t() | nil) :: String.t() | nil
  def normalize_tax_id(value, "PL") do
    case TaxId.normalize(value) do
      "PL" <> "" -> nil
      "PL" <> digits -> digits
      normalized -> normalized
    end
  end

  def normalize_tax_id(value, _country), do: TaxId.normalize(value)

  @doc """
  Normalizes PESEL values for matching and comparisons.
  """
  @spec normalize_pesel(String.t() | nil) :: String.t() | nil
  def normalize_pesel(value), do: Pesel.normalize(value)
end
