defmodule Firmowid.Invoicing.Changes.InheritItemMarkers do
  @moduledoc """
  Keeps the GTU and annex 15 marker of corrected lines on a correction.

  A correction line that does not mention a marker at all takes the one of the corrected
  state's line with the same name, so a correction issued through ChatGPT does not drop
  the markers an imported invoice carries. A line that states a marker, even as empty,
  keeps it, as does a line whose name matches no single corrected line. The edit form
  states the GTU of each line and cancellation states both markers. `PrepareCorrection`
  stores the corrected state as `invoice_reference`.

  A line without a VAT rate likewise takes the corrected line's one when the correction keeps
  the corrected invoice's rates (`Validations.CorrectedRatesNormalized`), so the buyer's usual
  rate does not silently replace, for example, an `oo` the invoice was issued with. When its
  name matches no single corrected line, it takes the rate all the corrected lines share.
  """
  use Ash.Resource.Change

  alias Firmowid.Invoicing.Validations.CorrectedRatesNormalized

  @doc "Fills an unmentioned `gtu` or `annex_15` on `sales_invoice_items` from the corrected line of the same name."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, _context) do
    with %{sales_invoice_items: reference_items} <- changeset.context[:invoice_reference],
         items when is_list(items) <- Ash.Changeset.get_argument(changeset, :sales_invoice_items) do
      keeps_rates? = CorrectedRatesNormalized.keeps_rates?(changeset)

      markers =
        reference_items
        |> Enum.group_by(& &1.name, &Map.take(&1, [:gtu, :annex_15, :vat_rate]))
        |> Map.filter(fn {_name, markers} -> length(markers) == 1 end)
        |> Map.new(fn {name, [markers]} -> {name, markers} end)

      unmatched = %{gtu: nil, annex_15: nil, vat_rate: shared_rate(reference_items)}

      Ash.Changeset.set_argument(
        changeset,
        :sales_invoice_items,
        Enum.map(items, &inherit(&1, markers, unmatched, keeps_rates?))
      )
    else
      _no_reference_or_items -> changeset
    end
  end

  defp inherit(item, markers, unmatched, keeps_rates?) do
    {name_key, gtu_key, annex_key, rate_key} = keys(item)
    reference = Map.get(markers, item[name_key], unmatched)

    item =
      item
      |> put_unmentioned(gtu_key, reference.gtu)
      |> put_unmentioned(annex_key, reference.annex_15)

    if keeps_rates? and is_nil(item[rate_key]),
      do: Map.put(item, rate_key, reference.vat_rate),
      else: item
  end

  defp shared_rate(reference_items) do
    case Enum.uniq_by(reference_items, & &1.vat_rate) do
      [%{vat_rate: rate}] -> rate
      _different_rates -> nil
    end
  end

  # A line just added in the form has string keys but no name yet.
  defp keys(item) do
    if Enum.any?(Map.keys(item), &is_binary/1),
      do: {"name", "gtu", "annex_15", "vat_rate"},
      else: {:name, :gtu, :annex_15, :vat_rate}
  end

  defp put_unmentioned(item, _key, nil), do: item

  defp put_unmentioned(item, key, value) do
    if Map.has_key?(item, key), do: item, else: Map.put(item, key, value)
  end
end
