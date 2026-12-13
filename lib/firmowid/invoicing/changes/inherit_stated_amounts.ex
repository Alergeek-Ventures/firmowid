defmodule Firmowid.Invoicing.Changes.InheritStatedAmounts do
  @moduledoc """
  Keeps the amounts an imported invoice states on the correction lines that repeat it.

  A correction issued in Firmowid is built from the form's lines, which state no amounts, so a
  line repeating one of the corrected document's would show Firmowid's calculation of its net,
  VAT and gross instead of the document's, and the correction would state a difference of its
  own. A line with the same name, quantity, unit price, discount and VAT rate as a line of the
  corrected state takes that line's stated amounts, and each corrected line answers for a
  distinct line: the lines that repeat the one at their index take it first, and the rest take
  the first line they repeat that is left. Every other line states none.
  """
  use Ash.Resource.Change

  @stated_fields [:stated_net_value, :stated_vat_value, :stated_gross_value]
  @stated_keys @stated_fields ++ Enum.map(@stated_fields, &to_string/1)

  @doc "Copies the stated amounts of the corrected line each line repeats."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, _context) do
    with %{sales_invoice_items: reference_items} <- changeset.context[:invoice_reference],
         items when is_list(items) <- Ash.Changeset.get_argument(changeset, :sales_invoice_items) do
      Ash.Changeset.set_argument(changeset, :sales_invoice_items, inherit(reference_items, items))
    else
      _no_reference_or_items -> changeset
    end
  end

  @doc "Drops each line's stated amounts and copies those of the corrected line it repeats."
  @spec inherit([struct()], [map()]) :: [map()]
  def inherit(reference_items, items) do
    items = Enum.map(items, &Map.drop(&1, @stated_keys))

    {reserved, used} = reserve_same_index(reference_items, items)

    {items, _used} =
      items
      |> Enum.with_index()
      |> Enum.map_reduce(used, fn {item, position}, used ->
        case Map.fetch(reserved, position) do
          {:ok, index} ->
            {put_stated(item, Enum.at(reference_items, index)), used}

          :error ->
            case match(reference_items, used, item) do
              nil ->
                {item, used}

              {reference, index} ->
                {put_stated(item, reference), MapSet.put(used, index)}
            end
        end
      end)

    items
  end

  # The form repeats the document's lines in their order, so each line that repeats the one at its
  # index takes it first: those lines are reserved before the rest are matched by content.
  defp reserve_same_index(reference_items, items) do
    items
    |> Enum.with_index()
    |> Enum.reduce({%{}, MapSet.new()}, fn {item, position}, {reserved, used} ->
      index = item_index(item, position)
      reference = Enum.at(reference_items, index)

      if reference && not MapSet.member?(used, index) && same_line?(reference, item) do
        {Map.put(reserved, position, index), MapSet.put(used, index)}
      else
        {reserved, used}
      end
    end)
  end

  defp item_index(item, position) do
    case value(item, :index) do
      index when is_integer(index) -> index
      _position -> position
    end
  end

  # The first line it repeats that no earlier correction line took.
  defp match(reference_items, used, item) do
    reference_items
    |> Enum.with_index()
    |> Enum.find(fn {reference, index} ->
      not MapSet.member?(used, index) and same_line?(reference, item)
    end)
  end

  defp same_line?(reference, item) do
    value(item, :name) == reference.name and value(item, :vat_rate) == reference.vat_rate and
      decimal_equal?(value(item, :quantity), reference.quantity) and
      decimal_equal?(value(item, :unit_price), reference.unit_price) and
      decimal_equal?(value(item, :discount), reference.discount)
  end

  defp put_stated(item, reference) do
    Enum.reduce(@stated_fields, item, fn field, item ->
      Map.put(item, key(item, field), Map.get(reference, field))
    end)
  end

  defp key(item, field) when is_map_key(item, "name"), do: to_string(field)
  defp key(_item, field), do: field

  defp value(item, field), do: Map.get(item, field, Map.get(item, to_string(field)))

  defp decimal_equal?(left, right) do
    case {decimal(left), decimal(right)} do
      {nil, nil} -> true
      {%Decimal{} = left, %Decimal{} = right} -> Decimal.equal?(left, right)
      _different -> false
    end
  end

  # The input comes from a form or a client, so a "-" or "1,2" means no match instead of raising.
  defp decimal(value) do
    case Decimal.cast(value) do
      {:ok, decimal} -> decimal
      :error -> nil
    end
  end
end
