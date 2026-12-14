defmodule Firmowid.Invoicing.Calculations.TaxIdType do
  @moduledoc """
  Tax ID type of a party (`:nip | :eu_vat | :other_id | :optional_id | :no_id`) derived
  from its PESEL, type and country. Reads the `buyer_*` fields unless the `pesel`, `type`
  and `country` options name others. The `other_tax_id` option names the boolean field that
  marks a company in another EU country identified by a tax ID other than its EU VAT number;
  a party without one leaves it nil.

  An expression, so data layers can evaluate it without loading records.
  Runtime equivalent: `Firmowid.Invoicing.CountryCodes.tax_id_type/4`.
  """
  use Ash.Resource.Calculation

  alias Firmowid.Invoicing.CountryCodes

  @eu_countries CountryCodes.eu_countries_with_aliases()

  @impl true
  def init(opts),
    do: Keyword.validate(opts, pesel: :buyer_pesel, type: :buyer_type, country: :buyer_country, other_tax_id: nil)

  @impl true
  def expression(opts, _context) do
    expr(
      cond do
        not is_nil(^ref(opts[:pesel])) and ^ref(opts[:pesel]) != "" -> :no_id
        ^ref(opts[:type]) == :individual -> :no_id
        ^ref(opts[:country]) == "PL" -> :nip
        ^ref(opts[:country]) in ^@eu_countries -> ^eu_company_id_type(opts[:other_tax_id])
        ^ref(opts[:country]) == "US" -> :optional_id
        true -> :other_id
      end
    )
  end

  defp eu_company_id_type(nil), do: :eu_vat

  defp eu_company_id_type(other_tax_id), do: expr(if ^ref(other_tax_id) == true, do: :other_id, else: :eu_vat)
end
