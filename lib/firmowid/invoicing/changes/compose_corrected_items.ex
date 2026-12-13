defmodule Firmowid.Invoicing.Changes.ComposeCorrectedItems do
  @moduledoc """
  Gives an imported correction the complete state after it.

  A correction in Firmowid keeps its whole state after the correction, while FA(3) lets it list
  only the lines it changes, before (`StanPrzed`) and after them, as well as all of them.
  `SalesInvoiceParser` reports the lines after the correction and each line it lists before it.
  The state before the correction is the one `reference_invoice` gives it once saved: the latest
  correction KSeF stored before it in the chain of the invoice `LinkCorrectedKsefInvoice` linked,
  or that invoice. A later correction may be imported first when this one was skipped before.

  Each line listed before the correction matches a distinct line of that state with the same VAT
  rate and net value to the grosz, preferring the same name, then the same quantity and unit
  price, then the same unit and GTU. A line that matches none means the document does not correct the state Firmowid holds,
  so the import is rejected. The state after is then the state before with each matched line
  replaced in place by the line listed after it in the same position, the lines listed after the
  last line listed before it appended, and the matched lines left without a line after them
  dropped. A correction that lists no line changes none, so it keeps the state before it.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceChain

  # The attributes of a line of the state before that the correction copies. The exchange rate is
  # copied only when the document states one for its own lines; otherwise `SetCurrencyRates` gives
  # the whole correction the rates of the invoice it corrects, which are the copied lines' too.
  @item_fields [
    :index,
    :name,
    :quantity,
    :unit,
    :unit_price,
    :discount,
    :vat_rate,
    :gtu,
    :annex_15
  ]

  @doc "Sets a linked correction's `sales_invoice_items` argument from the state before it."
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    corrected_invoice_id = Ash.Changeset.get_attribute(changeset, :corrected_invoice_id)

    if is_nil(corrected_invoice_id),
      do: changeset,
      else: compose_items(changeset, corrected_invoice_id, Ash.Context.to_opts(context))
  end

  defp compose_items(changeset, corrected_invoice_id, opts) do
    load = [
      sales_invoice_items: [:net_value],
      corrections: [sales_invoice_items: [:net_value]]
    ]

    with {:ok, corrected} <-
           SalesInvoice.by_id(corrected_invoice_id, Keyword.put(opts, :load, load)),
         before = before_items(corrected, changeset),
         {:ok, items} <- items_after(before, changeset) do
      Ash.Changeset.set_argument(changeset, :sales_invoice_items, items)
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  # The correction is not saved yet, so its storage time is all the chain compares it by.
  defp before_items(corrected, changeset) do
    before =
      SalesInvoiceChain.state_before(corrected, %{
        id: nil,
        locked_at: Ash.Changeset.get_attribute(changeset, :locked_at),
        inserted_at: nil
      })

    before.sales_invoice_items
  end

  defp items_after(before, changeset) do
    case Ash.Changeset.get_argument(changeset, :sales_invoice_items) do
      nil ->
        {:ok, Enum.map(before, &Map.take(&1, @item_fields))}

      after_items ->
        lines = Ash.Changeset.get_argument(changeset, :corrected_lines)

        with {:ok, positions} <- match_lines(before, lines) do
          {:ok, place(before, after_items, positions, copy_fields(after_items))}
        end
    end
  end

  defp copy_fields(after_items) do
    # A correction that only drops lines states no rate, so the copied lines take the corrected
    # invoice's rates like those of any correction that states none.
    if after_items != [] and Enum.all?(after_items, & &1[:currency_rate]),
      do: @item_fields ++ [:currency_rate],
      else: @item_fields
  end

  # The k-th line listed after the correction takes the place of the line matched by the k-th line
  # listed before it; lines listed after the last line before it are appended, and matched lines
  # the document leaves without a line after them are dropped.
  defp place(before, after_items, positions, fields) do
    replaced = Map.new(Enum.zip(positions, after_items))
    dropped = Enum.drop(positions, length(after_items))

    before
    |> Enum.with_index()
    |> Enum.flat_map(fn {line, position} ->
      cond do
        Map.has_key?(replaced, position) -> [replaced[position]]
        position in dropped -> []
        true -> [Map.take(line, fields)]
      end
    end)
    |> Kernel.++(Enum.drop(after_items, length(positions)))
    |> Enum.with_index()
    |> Enum.map(fn {item, index} -> Map.put(item, :index, index) end)
  end

  defp match_lines(before, lines), do: match_lines(Enum.with_index(before), lines, [])

  defp match_lines(_unused, [], positions), do: {:ok, Enum.reverse(positions)}

  defp match_lines(unused, [line | lines], positions) do
    case best_match(unused, line) do
      nil ->
        {:error,
         InvalidArgument.exception(
           field: :corrected_lines,
           message: gettext_noop("the items before correction differ from the invoice being corrected in Firmowid")
         )}

      {_candidate, position} ->
        match_lines(List.keydelete(unused, position, 1), lines, [position | positions])
    end
  end

  # The line of the state before a line listed before the correction names: the same VAT rate and
  # net value to the grosz, the same name first, then the same quantity and unit price, then the
  # same unit and GTU, and otherwise the first such line in the state's order.
  defp best_match(unused, line) do
    unused
    |> Enum.filter(fn {candidate, _position} -> same_amount?(candidate, line) end)
    |> Enum.min_by(&rank(&1, line), fn -> nil end)
  end

  defp same_amount?(candidate, line) do
    candidate.vat_rate == line.vat_rate and
      Decimal.equal?(Decimal.round(candidate.net_value, 2), Decimal.round(line.net, 2))
  end

  defp rank({candidate, position}, line) do
    {not same_name?(candidate, line), not same_price?(candidate, line), not same_details?(candidate, line), position}
  end

  defp same_name?(candidate, line), do: candidate.name == line.name

  defp same_details?(candidate, line), do: candidate.unit == line.unit and candidate.gtu == line.gtu

  defp same_price?(candidate, line) do
    Decimal.equal?(candidate.quantity, line.quantity) and
      not is_nil(line.unit_price) and Decimal.equal?(candidate.unit_price, line.unit_price)
  end
end
