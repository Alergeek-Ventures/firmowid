defmodule Firmowid.Invoicing.Changes.ComposeCorrectedItems do
  @moduledoc """
  Gives an imported correction the complete state after it.

  A correction in Firmowid keeps its whole state after the correction, while FA(3) lets it list
  only the lines it changes, before (`StanPrzed`) and after them, as well as all of them.
  `SalesInvoiceParser` reports the lines after the correction and each line it lists before it;
  a correction that lists its lines without the state before them states either the complete
  state after it, which then becomes the state as it is, or only its differences.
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

  A difference belongs to the line of the state before with the same name, VAT rate and quantity,
  or, when several share them, the one whose quantity is its opposite, or else the only line of
  that name and rate. It adds its quantity, net value and discount to that line's, and the amounts
  it changes it by to the ones that line states, so both documents' exact amounts survive. A
  difference that corrects an advance by rate group changes no quantity (`keeps_quantity?`), so the
  line keeps its own at another price. A line left with no quantity and no value stays as a zero
  line, as the correction that cancels an invoice records it. A difference that belongs to no line
  adds one with the amounts it states, and a line the document does not list stays as it is.

  A difference whose amounts fit several VAT rates of one FA(3) group (`other_rates`), such as a
  change of VAT alone, is one at the rate the state before has a line at.

  A line the document may have under the margin scheme or at the rate it names (`stated_rate`) is read as
  `MarginLineRates` tells. When that leaves several different states after the correction, the import is
  rejected, as the document does not show which lines it changes.

  A correction that leaves lines of the margin scheme without marking it itself keeps the scheme of the
  state before, and one that changes no line keeps its template (`invoice_type`). When either state has
  a line with VAT, the correction takes the Polish template, as the foreign one states VAT as not
  applicable.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.MarginLineRates
  alias Firmowid.Invoicing.Services.SalesInvoiceChain
  alias Firmowid.Ksef.VatRate

  # The amounts a line of the state before shows, which a difference adds to its stated amounts.
  @totals [:net_value, :vat_value, :gross_value]

  # Far above the rounding of any number of corrections and far below a grosz.
  @discount_remainder Decimal.new("0.000001")
  # The last of the 8 decimals a unit price has.
  @price_unit Decimal.new("0.00000001")

  @grosz Decimal.new("0.01")

  # The attributes of a line of the state before that the correction copies. The exchange rate is
  # copied only when the document states one for its own lines; otherwise `SetCurrencyRates` gives
  # the whole correction the rates of the invoice it corrects, which are the copied lines' too.
  # The amounts the state before states are copied so the correction shows them exactly.
  @item_fields [
    :index,
    :name,
    :quantity,
    :unit,
    :unit_price,
    :discount,
    :vat_rate,
    :gtu,
    :annex_15,
    :stated_net_value,
    :stated_vat_value,
    :stated_gross_value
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
      sales_invoice_items: @totals,
      corrections: [sales_invoice_items: @totals]
    ]

    with {:ok, corrected} <-
           SalesInvoice.by_id(corrected_invoice_id, Keyword.put(opts, :load, load)),
         before = state_before(corrected, changeset),
         {:ok, items} <- items_after(before.sales_invoice_items, changeset) do
      changeset
      |> set_invoice_type(before, items)
      |> Ash.Changeset.set_argument(:sales_invoice_items, items)
      |> keep_margin_scheme(before, items)
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  # The correction is not saved yet, so its storage time is all the chain compares it by.
  defp state_before(corrected, changeset) do
    SalesInvoiceChain.state_before(corrected, %{
      id: nil,
      locked_at: Ash.Changeset.get_attribute(changeset, :locked_at),
      inserted_at: nil
    })
  end

  defp keep_margin_scheme(changeset, before, items) do
    if is_nil(Ash.Changeset.get_attribute(changeset, :margin_scheme)) and
         Enum.any?(items, &is_nil(&1.vat_rate)),
       do: Ash.Changeset.force_change_attribute(changeset, :margin_scheme, before.margin_scheme),
       else: changeset
  end

  # The parser chooses the template by the VAT rates the document states, which may leave out the
  # lines with VAT it keeps. One that changes no line may state no rate at all.
  defp set_invoice_type(changeset, before, items) do
    cond do
      Enum.any?(
        before.sales_invoice_items ++ items,
        &Decimal.gt?(VatRate.to_numeric(&1.vat_rate), 0)
      ) ->
        Ash.Changeset.force_change_attribute(changeset, :invoice_type, :poland)

      is_nil(Ash.Changeset.get_argument(changeset, :sales_invoice_items)) and
          is_nil(Ash.Changeset.get_argument(changeset, :corrected_difference_lines)) ->
        Ash.Changeset.force_change_attribute(changeset, :invoice_type, before.invoice_type)

      true ->
        changeset
    end
  end

  defp items_after(before, changeset) do
    document =
      Map.new(
        [:sales_invoice_items, :corrected_lines, :corrected_difference_lines],
        &{&1, Ash.Changeset.get_argument(changeset, &1)}
      )

    case MarginLineRates.readings(document, before) do
      :too_many -> {:error, unclear_lines_error()}
      [document] -> compose(before, document)
      documents -> documents |> Stream.map(&compose(before, &1)) |> only_state()
    end
  end

  # Readings that leave lines of the same name, rate, quantity and value are the same state.
  defp only_state(results) do
    states =
      results
      |> Stream.filter(&match?({:ok, _items}, &1))
      |> Stream.uniq_by(fn {:ok, items} ->
        Enum.frequencies_by(
          items,
          &{&1.name, &1.vat_rate, Decimal.normalize(&1.quantity), Decimal.normalize(MarginLineRates.line_value(&1))}
        )
      end)
      |> Enum.take(2)

    case states do
      [] -> results |> Enum.take(1) |> hd()
      [state] -> state
      _several -> {:error, unclear_lines_error()}
    end
  end

  defp unclear_lines_error do
    InvalidArgument.exception(
      field: :corrected_lines,
      message:
        gettext_noop(
          "the invoice being corrected has items of the same name under the margin scheme and outside it, and the correction does not show which of them it changes"
        )
    )
  end

  defp compose(before, %{sales_invoice_items: nil, corrected_difference_lines: nil}),
    do: {:ok, Enum.map(before, &Map.take(&1, @item_fields))}

  defp compose(before, %{sales_invoice_items: nil, corrected_difference_lines: lines}),
    do: apply_differences(before, Enum.map(lines, &at_rate_before(&1, before)))

  # The document lists the complete state after the correction, with none before it.
  defp compose(_before, %{sales_invoice_items: after_items, corrected_lines: nil}),
    do: {:ok, Enum.map(after_items, &Map.take(&1, copy_fields(after_items)))}

  defp compose(before, %{sales_invoice_items: after_items, corrected_lines: lines}),
    do: compose_lines(before, after_items, lines)

  defp compose_lines(before, after_items, lines) do
    with {:ok, positions} <- match_lines(before, lines) do
      {:ok, place(before, after_items, positions, copy_fields(after_items))}
    end
  end

  defp copy_fields(after_items) do
    # The document's own rates stay only when every line it lists states one; otherwise its lines
    # take the corrected invoice's rates, as those of a correction that states none do.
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

  # A difference whose amounts fit several VAT rates takes the one the state before has a line at.
  defp at_rate_before(line, before) do
    rates = Enum.map(before, & &1.vat_rate)

    if line.vat_rate in rates,
      do: line,
      else: Map.merge(line, Enum.find(line[:other_rates] || [], %{}, &(&1.vat_rate in rates)))
  end

  # Each difference changes the line it names, and a difference that names none adds a line.
  defp apply_differences(before, lines) do
    result =
      Enum.reduce_while(lines, {Enum.with_index(before), %{}, []}, fn line, {unused, changed, added} ->
        case match_difference(unused, line) do
          nil ->
            append_difference(unused, changed, added, line)

          {candidate, position} ->
            case change_line(candidate, line) do
              {:ok, change} ->
                updated = Map.put(changed, position, change)

                {:cont, {List.keydelete(unused, position, 1), updated, added}}

              {:error, error} ->
                {:halt, {:error, error}}
            end
        end
      end)

    case result do
      {:error, error} -> {:error, error}
      {_unused, changed, added} -> {:ok, state_after(before, changed, added)}
    end
  end

  # A difference that belongs to no line adds one, unless it adds neither a quantity nor a value;
  # one that states no quantity would leave a value belonging to no line.
  defp append_difference(unused, changed, added, line) do
    cond do
      not Decimal.eq?(line.quantity, 0) -> {:cont, {unused, changed, [new_line(line) | added]}}
      Decimal.eq?(line.net, 0) -> {:cont, {unused, changed, added}}
      true -> {:halt, {:error, zero_quantity_error()}}
    end
  end

  # The line of the state before a difference names: the one of the same name and VAT rate with
  # the same quantity, or, when several share them, the one whose quantity it cancels, or else the
  # only one of that name and rate.
  defp match_difference(unused, line) do
    candidates =
      Enum.filter(unused, fn {candidate, _position} ->
        candidate.name == line.name and candidate.vat_rate == line.vat_rate
      end)

    case candidates do
      [only] ->
        only

      [] ->
        nil

      several ->
        Enum.find(several, &same_quantity?(&1, line)) || Enum.find(several, &cancels?(&1, line))
    end
  end

  defp same_quantity?({candidate, _position}, line), do: Decimal.equal?(candidate.quantity, line.quantity)

  defp cancels?({candidate, _position}, line), do: Decimal.equal?(candidate.quantity, Decimal.negate(line.quantity))

  # A difference adds its quantity and net value to the line. A line left with no quantity and no
  # value is the zero line Firmowid records a removed line as; one left with a value could not
  # be stored.
  defp change_line(candidate, line) do
    quantity = changed_quantity(candidate, line)
    net = Decimal.add(candidate.net_value, line.net)

    cond do
      not Decimal.eq?(quantity, 0) ->
        {:ok,
         changed_line(
           candidate,
           quantity,
           net,
           add_discount(candidate.discount, line.discount),
           line
         )}

      Decimal.eq?(Decimal.round(net, 2), 0) ->
        {:ok, zero_line(candidate)}

      true ->
        {:error, zero_quantity_error()}
    end
  end

  # A line an earlier correction left with no quantity cannot take a value, so it gets the
  # difference's one unit back.
  defp changed_quantity(candidate, line) do
    if line[:keeps_quantity?] && not Decimal.eq?(candidate.quantity, 0),
      do: candidate.quantity,
      else: Decimal.add(candidate.quantity, line.quantity)
  end

  defp zero_quantity_error do
    InvalidArgument.exception(
      field: :corrected_difference_lines,
      message: gettext_noop("Quantity must be greater than zero.")
    )
  end

  # A line keeps the discount it had and takes the one the difference states. The net discounts of
  # lines priced in gross are each rounded to 8 decimals, so ones that cancel may leave a few units of
  # the last decimal, which are no discount.
  defp add_discount(discount, nil), do: discount
  defp add_discount(nil, discount), do: discount

  defp add_discount(discount, difference_discount) do
    sum = Decimal.add(discount, difference_discount)

    if Decimal.lt?(Decimal.abs(sum), @discount_remainder), do: Decimal.new(0), else: sum
  end

  # A line keeps its place, its identity and its details, and takes the quantity, the discount and
  # the net value the difference gives it at a unit price that reproduces them. Its stated amounts
  # are the ones it stated plus the amounts the difference changes it by, so it shows what the
  # document does.
  defp changed_line(candidate, quantity, net, discount, line) do
    {changed_net, changed_vat, changed_gross} = difference_amounts(line)

    %{
      index: candidate.index,
      name: candidate.name,
      unit: candidate.unit,
      quantity: quantity,
      unit_price: changed_price(candidate.unit_price, line, net, discount, quantity),
      discount: discount,
      vat_rate: candidate.vat_rate,
      gtu: candidate.gtu,
      annex_15: candidate.annex_15,
      stated_net_value: stated_sum(candidate.net_value, changed_net),
      stated_vat_value: stated_sum(candidate.vat_value, changed_vat),
      stated_gross_value: stated_sum(candidate.gross_value, changed_gross)
    }
  end

  # The amounts a difference changes the line by, with the ones it leaves out computed as a line's
  # are: the gross less the net when it states both, the VAT of its net at its rate, or the VAT
  # share of its gross; its gross is its net plus the VAT.
  defp difference_amounts(line) do
    net = line.stated_net_value || line.net

    vat =
      line.stated_vat_value ||
        case {line.stated_net_value, line.stated_gross_value} do
          {stated_net, gross} when not is_nil(stated_net) and not is_nil(gross) ->
            Decimal.sub(gross, stated_net)

          {nil, gross} when not is_nil(gross) ->
            gross_vat(gross, line.vat_rate)

          _net_based ->
            Decimal.mult(net, rate_fraction(line.vat_rate))
        end

    {net, vat, line.stated_gross_value || Decimal.add(net, vat)}
  end

  defp rate_fraction(vat_rate), do: Decimal.div(VatRate.to_numeric(vat_rate), 100)

  defp gross_vat(gross, vat_rate) do
    rate = VatRate.to_numeric(vat_rate)
    Decimal.div(Decimal.mult(gross, rate), Decimal.add(100, rate))
  end

  # The line states an amount only when it stated one before; the difference then changes it.
  defp stated_sum(nil, _difference), do: nil
  defp stated_sum(before, difference), do: Decimal.add(before, difference)

  # A removed line keeps its place and identity with no quantity, price or discount.
  defp zero_line(candidate) do
    %{
      index: candidate.index,
      name: candidate.name,
      unit: candidate.unit,
      quantity: Decimal.new(0),
      unit_price: Decimal.new("0.00"),
      discount: nil,
      vat_rate: candidate.vat_rate,
      gtu: candidate.gtu,
      annex_15: candidate.annex_15
    }
  end

  # A difference that states the line's own price does not change it, though the values of both, each
  # rounded to the grosz, may no longer give it: 1.5 x 33.33 is 50.00, and twice that is 3 x 33.33333333.
  defp changed_price(price, line, net, discount, quantity) do
    if states_price?(line, price) and
         covers_discount?(price, quantity, discount || Decimal.new(0)),
       do: price,
       else: unit_price(price, net, discount, quantity)
  end

  # Whether the difference states this net price (P_9A) and a value less than a grosz off it.
  defp states_price?(%{stated_unit_price: %Decimal{} = stated} = line, price) do
    value = stated |> Decimal.mult(line.quantity) |> Decimal.sub(line.discount || Decimal.new(0))

    Decimal.equal?(stated, price) and
      value |> Decimal.sub(line.net) |> Decimal.abs() |> Decimal.lt?(@grosz)
  end

  defp states_price?(_line, _price), do: false

  # The line keeps the price it had while that still gives its value before the discount, and takes
  # the one that value gives otherwise. A price is off by less than a unit of its last decimal, so
  # its value by less than that times the quantity, and a net discount by the remainder above.
  defp unit_price(price, net, discount, quantity) do
    discount = discount || Decimal.new(0)
    value = Decimal.add(net, discount)
    remainder = if Decimal.eq?(discount, 0), do: Decimal.new(0), else: @discount_remainder
    tolerance = quantity |> Decimal.abs() |> Decimal.mult(@price_unit) |> Decimal.add(remainder)
    difference = price |> Decimal.mult(quantity) |> Decimal.sub(value) |> Decimal.abs()

    if Decimal.lt?(difference, tolerance) and covers_discount?(price, quantity, discount),
      do: price,
      else: derived_price(Decimal.div(value, quantity), discount, quantity)
  end

  # Rounded away from zero only when the discount, one of the whole line, would otherwise exceed the
  # line's value.
  defp derived_price(exact, discount, quantity) do
    price = Decimal.round(exact, 8)
    if covers_discount?(price, quantity, discount), do: price, else: Decimal.round(exact, 8, :up)
  end

  # A discount has the sign of the line's value before it and does not exceed it.
  defp covers_discount?(price, quantity, discount) do
    value = Decimal.mult(price, quantity)

    case Decimal.compare(discount, 0) do
      :gt -> not Decimal.lt?(value, discount)
      :lt -> not Decimal.gt?(value, discount)
      :eq -> true
    end
  end

  defp new_line(line) do
    %{
      name: line.name,
      unit: line.unit,
      quantity: line.quantity,
      unit_price: line.unit_price,
      discount: line.discount,
      vat_rate: line.vat_rate,
      gtu: line.gtu,
      annex_15: line.annex_15,
      stated_net_value: line.stated_net_value,
      stated_vat_value: line.stated_vat_value,
      stated_gross_value: line.stated_gross_value
    }
  end

  # The state before with each changed line in its place, and the lines the differences add after it.
  defp state_after(before, changed, added) do
    before
    |> Enum.with_index()
    |> Enum.map(fn {line, position} ->
      Map.get(changed, position) || Map.take(line, @item_fields)
    end)
    |> Kernel.++(Enum.reverse(added))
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
