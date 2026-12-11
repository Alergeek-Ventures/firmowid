defmodule Firmowid.Invoicing.Services.CollectiveCorrectionSplit do
  @moduledoc """
  Divides a collective correction's VAT rate group differences among the invoices it corrects.

  A collective correction (`art. 106j ust. 3`) states only the net and VAT difference of each
  VAT rate group, never which invoice a part belongs to. Each group's net is split in proportion
  to the invoices' net in that group in their current state. When none of them has net in the
  group, their gross totals are the weights instead. The group's VAT is split with the same
  weights. Amounts are rounded to the grosz with the largest-remainder method, so the shares of
  each group add up exactly to that group's net and VAT.
  """

  @zero Decimal.new(0)
  @grosz Decimal.new("0.01")

  @typedoc "An invoice with its current state: the items and the gross total after its corrections."
  @type invoice :: %{
          id: term(),
          items: [%{net_value: Decimal.t(), vat_rate: String.t()}],
          gross: Decimal.t()
        }

  @typedoc "The correction's VAT difference per net and VAT rate group."
  @type ksef_vat :: %{
          net_groups: [%{rates: [String.t()], net: Decimal.t()}],
          groups: [%{rates: [String.t()], vat: Decimal.t()}]
        }

  @typedoc "One invoice's part of the correction's differences."
  @type share :: %{
          sales_invoice_id: term(),
          net: Decimal.t(),
          vat: Decimal.t(),
          gross: Decimal.t()
        }

  @doc """
  Returns one share per invoice, in the order of `invoices`. The shares' net and VAT add up to
  the correction's totals per rate group, and their gross to its `P_15`.
  """
  @spec split([invoice()], ksef_vat()) :: [share()]
  def split(invoices, %{net_groups: net_groups, groups: groups}) do
    vat_by_rates = Map.new(groups, &{&1.rates, &1.vat})

    totals =
      Enum.reduce(net_groups, Enum.map(invoices, fn _ -> %{net: @zero, vat: @zero} end), fn group, totals ->
        vat = Map.get(vat_by_rates, group.rates, @zero)
        weights = weights(invoices, group.rates)
        nets = allocate(group.net, weights)
        vats = allocate(vat, weights)

        [totals, nets, vats]
        |> Enum.zip()
        |> Enum.map(fn {total, net, vat} ->
          %{net: Decimal.add(total.net, net), vat: Decimal.add(total.vat, vat)}
        end)
      end)

    [invoices, totals]
    |> Enum.zip()
    |> Enum.map(fn {invoice, total} ->
      %{
        sales_invoice_id: invoice.id,
        net: total.net,
        vat: total.vat,
        gross: Decimal.add(total.net, total.vat)
      }
    end)
  end

  # The invoices' net in the group's rates, or their gross totals when none of them has net there,
  # or equal weights when even the gross totals are zero.
  defp weights(invoices, rates) do
    net = Enum.map(invoices, &net_in_rates(&1.items, rates))

    if Enum.all?(net, &Decimal.eq?(&1, @zero)) do
      gross = Enum.map(invoices, & &1.gross)

      if Enum.all?(gross, &Decimal.eq?(&1, @zero)),
        do: List.duplicate(Decimal.new(1), length(invoices)),
        else: gross
    else
      net
    end
  end

  defp net_in_rates(items, rates) do
    for(%{vat_rate: rate, net_value: net} <- items, rate in rates, reduce: @zero) do
      sum -> Decimal.add(sum, net)
    end
  end

  # Rounds each weight's part to the grosz and gives the grosz left over to the largest
  # remainders, so the parts add up to the amount exactly.
  defp allocate(_amount, []), do: []

  defp allocate(amount, weights) do
    total = Enum.reduce(weights, @zero, &Decimal.add/2)

    if Decimal.eq?(total, @zero) do
      allocate(amount, List.duplicate(Decimal.new(1), length(weights)))
    else
      cents = amount |> Decimal.mult(100) |> Decimal.round(0, :half_up) |> Decimal.to_integer()

      exact =
        Enum.map(weights, &Decimal.mult(Decimal.new(cents), Decimal.div(&1, total)))

      parts =
        Enum.map(exact, &(&1 |> Decimal.round(0, :floor) |> Decimal.to_integer()))

      leftover = cents - Enum.sum(parts)

      extra =
        exact
        |> Enum.zip(parts)
        |> Enum.with_index()
        |> Enum.map(fn {{exact, part}, index} -> {Decimal.sub(exact, part), index} end)
        |> Enum.sort(fn {first, first_index}, {second, second_index} ->
          case Decimal.compare(first, second) do
            :gt -> true
            :lt -> false
            :eq -> first_index < second_index
          end
        end)
        |> Enum.take(leftover)
        |> Enum.frequencies_by(fn {_remainder, index} -> index end)

      parts
      |> Enum.with_index()
      |> Enum.map(fn {part, index} ->
        Decimal.mult(Decimal.new(part + Map.get(extra, index, 0)), @grosz)
      end)
    end
  end
end
