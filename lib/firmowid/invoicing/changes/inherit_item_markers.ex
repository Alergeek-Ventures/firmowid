defmodule Firmowid.Invoicing.Changes.InheritItemMarkers do
  @moduledoc """
  Keeps the GTU and annex 15 marker of corrected lines on a correction.

  A correction line that does not mention a marker at all takes the one of the corrected
  state's line with the same name, so a correction issued through ChatGPT does not drop
  the markers an imported invoice carries. A line that states a marker, even as empty,
  keeps it, as does a line whose name matches no single corrected line. The edit form
  states the GTU of each line and cancellation states both markers. `PrepareCorrection`
  stores the corrected state as `invoice_reference`.
  """
  use Ash.Resource.Change

  @doc "Fills an unmentioned `gtu` or `annex_15` on `sales_invoice_items` from the corrected line of the same name."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, _context) do
    with %{sales_invoice_items: reference_items} <- changeset.context[:invoice_reference],
         items when is_list(items) <- Ash.Changeset.get_argument(changeset, :sales_invoice_items) do
      markers =
        reference_items
        |> Enum.group_by(& &1.name, &Map.take(&1, [:gtu, :annex_15]))
        |> Map.filter(fn {_name, markers} -> length(markers) == 1 end)
        |> Map.new(fn {name, [markers]} -> {name, markers} end)

      Ash.Changeset.set_argument(
        changeset,
        :sales_invoice_items,
        Enum.map(items, &inherit(&1, markers))
      )
    else
      _no_reference_or_items -> changeset
    end
  end

  defp inherit(item, markers) do
    {name_key, gtu_key, annex_key} = keys(item)

    case Map.get(markers, item[name_key]) do
      nil ->
        item

      reference ->
        item
        |> put_unmentioned(gtu_key, reference.gtu)
        |> put_unmentioned(annex_key, reference.annex_15)
    end
  end

  defp keys(item) when is_map_key(item, "name"), do: {"name", "gtu", "annex_15"}
  defp keys(_item), do: {:name, :gtu, :annex_15}

  defp put_unmentioned(item, _key, nil), do: item

  defp put_unmentioned(item, key, value) do
    if Map.has_key?(item, key), do: item, else: Map.put(item, key, value)
  end
end
