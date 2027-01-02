defmodule Firmowid.Invoicing.Services.MarginLineRates do
  @moduledoc """
  Tells which lines of a correction under the margin scheme are in the scheme and which are at the rate
  they name.

  A line in the scheme may name a rate, such as "zw", and a correction states no total for a rate whose
  lines keep their sum. `SalesInvoiceParser` reports a line that names such a rate in the scheme, with the
  rate as `:stated_rate`, and the state before the correction tells which of the two it is:

  1. It is what the line of that state with the same name is: the one with the same value too, which a
     difference does not state, or else any. When none has that name, it is what the one with the same
     value is. A line that fits none is in the scheme, as one at a rate without a total is not new.
  2. When lines of both kinds fit it, a line after the correction is what the line it replaces is.
  3. What is still open is settled by the total: the lines at the rate must keep their sum. Several
     choices may do that.

  When no choice does, the document may list its lines after the correction in another order than before
  it, so rule 2 is left out. When none does then either, a changed line may have got the value of another
  one, so it is told by its name alone, with rule 2 and then without it.
  """

  # A document that leaves this much open does not tell its lines apart.
  @max_sums 50_000
  @max_choices 1000

  @typedoc """
  The lines a correction lists, by the import's argument: after it, before it, or its differences. The
  arguments it does not use are nil.
  """
  @type document :: %{
          sales_invoice_items: [map()] | nil,
          corrected_lines: [map()] | nil,
          corrected_difference_lines: [map()] | nil
        }

  @doc """
  Returns the document with each line at its rate, in every way the totals allow, given the lines of the
  state before it with their `:net_value`. It is `:too_many` when too many lines are open to tell.

  When the totals allow none, it is the document with every line that fits both kinds in the scheme, which
  the import then compares with the totals itself.
  """
  @spec readings(document(), [map()]) :: [document()] | :too_many
  def readings(document, before) do
    lines =
      for {argument, lines} <- document,
          {line, position} <- Enum.with_index(lines || []),
          into: %{} do
        {{argument, position}, line}
      end

    fitting = Map.new(lines, fn {key, line} -> {key, fitting_rate(key, line, before)} end)

    named =
      Map.new(fitting, fn {key, rate} -> {key, named_rate(rate, key, lines[key], before)} end)

    attempts = [replaced_rates(fitting, lines), fitting, replaced_rates(named, lines), named]
    sums_before = sums_before(document, before)

    Enum.find_value(attempts, [read(document, fitting, [])], fn rates ->
      case choices(lines, rates, sums_before) do
        :too_many -> :too_many
        [] -> nil
        choices -> Enum.map(choices, &read(document, rates, &1))
      end
    end)
  end

  @doc "The value of a listed line to the grosz: its net value, and the gross one of a line in the scheme."
  @spec line_value(map()) :: Decimal.t()
  def line_value(%{net: net}), do: Decimal.round(net, 2)
  def line_value(%{stated_gross_value: %Decimal{} = value}), do: Decimal.round(value, 2)

  def line_value(line) do
    line.unit_price
    |> Decimal.mult(line.quantity)
    |> Decimal.sub(line.discount || 0)
    |> Decimal.round(2)
  end

  # `:open` when lines both in the scheme and at the stated rate fit the line equally.
  defp fitting_rate({argument, _position}, %{stated_rate: stated} = line, before) when not is_nil(stated) do
    candidates = Enum.filter(before, &(&1.vat_rate in [nil, stated]))
    named = Enum.filter(candidates, &(&1.name == line.name))
    same_value? = &(argument != :corrected_difference_lines and same_value?(&1, line))

    [Enum.filter(named, same_value?), named, Enum.filter(candidates, same_value?)]
    |> Enum.find([], &(&1 != []))
    |> only_rate()
  end

  defp fitting_rate(_key, line, _before), do: line.vat_rate

  defp same_value?(candidate, line), do: Decimal.equal?(Decimal.round(candidate.net_value, 2), line_value(line))

  defp only_rate(candidates) do
    case candidates |> Enum.map(& &1.vat_rate) |> Enum.uniq() do
      [] -> nil
      [rate] -> rate
      _both -> :open
    end
  end

  defp replaced_rates(rates, lines),
    do: Map.new(rates, fn {key, rate} -> {key, replaced_rate(rate, key, lines, rates)} end)

  # An open line after the correction takes the rate of the line listed before it in the same position, or
  # shares its choice (`{:as, key}`) when that one is open too.
  defp replaced_rate(:open, {:sales_invoice_items, position} = key, lines, rates) do
    replaced = {:corrected_lines, position}
    stated = lines[key].stated_rate

    case rates do
      %{^replaced => :open} ->
        if lines[replaced].stated_rate == stated, do: {:as, replaced}, else: :open

      %{^replaced => rate} when rate in [nil, stated] ->
        rate

      _none ->
        :open
    end
  end

  defp replaced_rate(rate, _key, _lines, _rates), do: rate

  # A line after the correction is open when lines of both kinds have its name, whatever its value.
  defp named_rate(rate, {:sales_invoice_items, _position}, %{stated_rate: stated} = line, before)
       when not is_nil(stated) do
    named = Enum.filter(before, &(&1.vat_rate in [nil, stated] and &1.name == line.name))
    if only_rate(named) == :open, do: :open, else: rate
  end

  defp named_rate(rate, _key, _line, _before), do: rate

  # The sum per rate that a document listing only its complete state after the correction must keep. Any
  # other document lists what it changes before and after the change, or the difference, which add up to none.
  defp sums_before(%{sales_invoice_items: [_ | _], corrected_lines: nil}, before) do
    before
    |> Enum.group_by(& &1.vat_rate, &grosze(&1.net_value))
    |> Map.new(fn {rate, values} -> {rate, Enum.sum(values)} end)
  end

  defp sums_before(_document, _before), do: %{}

  # The choices that keep each rate's sum, as lists of the open lines at the rate they state.
  defp choices(lines, rates, sums_before) do
    stated_rates = for {_key, %{stated_rate: stated}} <- lines, stated, uniq: true, do: stated

    stated_rates
    |> Enum.map(&open_lines(&1, lines, rates, sums_before))
    |> Enum.reduce_while([[]], fn {groups, missing}, choices ->
      with groups when is_list(groups) <- with_sums(groups),
           choices =
             Stream.flat_map(choices, fn choice ->
               Stream.map(adding_up(groups, missing), &(&1 ++ choice))
             end),
           choices = Enum.take(choices, @max_choices + 1),
           true <- length(choices) <= @max_choices do
        {:cont, choices}
      else
        _too_many -> {:halt, :too_many}
      end
    end)
  end

  # The open lines that name the rate, with what each would add to the rate's sum, and what they must add
  # together. Equal lines are one group, as it only matters how many of them are at the rate.
  defp open_lines(stated, lines, rates, sums_before) do
    changed = Enum.sum(for {key, ^stated} <- rates, do: change(key, lines))
    missing = Map.get(sums_before, stated, 0) - changed

    open =
      for {key, :open} <- rates, lines[key].stated_rate == stated do
        followers = for {follower, {:as, ^key}} <- rates, do: follower
        {key, Enum.sum(Enum.map([key | followers], &change(&1, lines)))}
      end

    groups =
      open
      |> Enum.filter(&may_add?(&1, open, missing))
      |> Enum.group_by(fn {key, value} -> {value, content(key, lines)} end, &elem(&1, 0))
      |> Enum.map(fn {{value, _content}, keys} -> {keys, value} end)

    {groups, missing}
  end

  # What makes two lines equal: all they state, and for one before the correction also the line replacing it.
  # Which line a difference changes depends on the ones before it, so each is its own.
  defp content({:corrected_difference_lines, _position} = key, _lines), do: key

  defp content({:corrected_lines, position} = key, lines),
    do: {lines[key], content({:sales_invoice_items, position}, lines)}

  defp content(key, lines), do: lines |> Map.get(key, %{}) |> Map.delete(:index)

  defp change({:corrected_lines, _position} = key, lines), do: -grosze(line_value(lines[key]))
  defp change(key, lines), do: grosze(line_value(lines[key]))

  defp grosze(amount), do: amount |> Decimal.round(2) |> Decimal.mult(100) |> Decimal.to_integer()

  # Whether the other open lines can add the rest.
  defp may_add?({_key, value} = line, open, missing) do
    others = for {_key, value} <- List.delete(open, line), do: value

    (missing - value) in Enum.sum(Enum.filter(others, &(&1 < 0)))..Enum.sum(Enum.filter(others, &(&1 > 0)))
  end

  # Each group with every sum it and the ones after it can add.
  defp with_sums(groups) do
    groups
    |> Enum.reverse()
    |> Enum.reduce_while({[], MapSet.new([0])}, fn {keys, value}, {groups, sums} ->
      sums =
        for sum <- sums, count <- 0..length(keys), into: MapSet.new(), do: sum + count * value

      if MapSet.size(sums) > @max_sums,
        do: {:halt, {:too_many, sums}},
        else: {:cont, {[{keys, value, sums} | groups], sums}}
    end)
    |> elem(0)
  end

  defp adding_up([], missing), do: if(missing == 0, do: [[]], else: [])

  defp adding_up([{keys, value, sums} | groups], missing) do
    if missing in sums,
      do:
        Stream.flat_map(0..length(keys), fn count ->
          groups
          |> adding_up(missing - count * value)
          |> Stream.map(&(Enum.take(keys, count) ++ &1))
        end),
      else: []
  end

  defp read(document, rates, at_stated_rate) do
    Map.new(document, fn {argument, lines} ->
      {argument, lines && Enum.with_index(lines, &read_line(&1, {argument, &2}, rates, at_stated_rate))}
    end)
  end

  defp read_line(line, key, rates, at_stated_rate) do
    {stated, line} = Map.pop(line, :stated_rate)

    rate =
      case rates[key] do
        :open -> if key in at_stated_rate, do: stated
        {:as, replaced} -> if replaced in at_stated_rate, do: stated
        rate -> rate
      end

    %{line | vat_rate: rate}
  end
end
