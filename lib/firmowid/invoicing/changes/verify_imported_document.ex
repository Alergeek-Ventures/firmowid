defmodule Firmowid.Invoicing.Changes.VerifyImportedDocument do
  @moduledoc """
  Rejects an imported invoice whose saved state does not reproduce the KSeF document.

  Firmowid recalculates totals from line net values, keeps a correction's complete
  state after it and converts a foreign-currency invoice's VAT at its lines' exchange rates.
  Once the import is saved, its gross total (for a correction, the change between the rounded
  gross totals after and before it) must equal the document's `P_15`, each rate group's net and
  VAT must match its `P_13_x` and `P_14_x`, and its VAT in PLN must be `P_14_xW` converted from
  its lines in one of the lawful ways (`conversions/0`).
  A group's net, VAT and PLN VAT may differ by one grosz: issuers round amounts and convert
  VAT per line or per group, and both are lawful.
  Otherwise the error rolls the import back and a warning logs what differed: each rate
  group's difference and the exchange rates, not the document's totals. A difference
  equals a group's amount only when Firmowid has nothing in that group.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias Firmowid.Invoicing.CurrencyRates
  alias Firmowid.Ksef.VatRate

  require Logger

  # How far a rate group's net, VAT or PLN VAT may differ from the document.
  @rounding_tolerance Decimal.new("0.01")

  @doc """
  Compares the saved invoice with the `ksef_gross_total` and `ksef_vat` arguments.
  """
  @spec change(Ash.Changeset.t(), keyword(), Ash.Resource.Change.Context.t()) :: Ash.Changeset.t()
  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn changeset, invoice ->
      opts = Ash.Context.to_opts(context)

      invoice =
        Ash.load!(
          invoice,
          [:gross_value, :reference_invoice, sales_invoice_items: [:net_value, :vat_value]],
          opts
        )

      reference =
        invoice.reference_invoice &&
          Ash.load!(
            invoice.reference_invoice,
            [:gross_value, sales_invoice_items: [:net_value, :vat_value]],
            opts
          )

      gross_total = Ash.Changeset.get_argument(changeset, :ksef_gross_total)
      vat = Ash.Changeset.get_argument(changeset, :ksef_vat)

      with :ok <- check_total(invoice, reference, gross_total),
           :ok <- check_vat_groups(invoice, reference, vat),
           :ok <- check_vat_pln(invoice, reference, vat) do
        {:ok, invoice}
      end
    end)
  end

  # A correction states the change it makes, and KSeF rounds the gross of each state before
  # subtracting them, so each side is rounded first.
  defp check_total(invoice, reference, gross_total) do
    change =
      case reference do
        nil ->
          Decimal.round(invoice.gross_value, 2)

        reference ->
          Decimal.sub(
            Decimal.round(invoice.gross_value, 2),
            Decimal.round(reference.gross_value, 2)
          )
      end

    if Decimal.equal?(change, gross_total),
      do: :ok,
      else:
        error(
          :ksef_gross_total,
          gettext_noop("the recalculated gross amount differs from the invoice in KSeF")
        )
  end

  # Each P_14_x is its rate group's VAT rounded to the grosz; for a correction, the change
  # between the rounded groups after and before it. Rounding the net of each gross-priced line
  # instead moves a grosz between a group's net and VAT while its gross stays the same.
  defp check_vat_groups(invoice, reference, %{groups: groups, net_groups: net_groups}) do
    vat = group_differences(groups, :vat, &group_change(invoice, reference, &1, :vat_value))
    net = group_differences(net_groups, :net, &group_change(invoice, reference, &1, :net_value))

    if vat == [] and net == [] do
      :ok
    else
      Logger.warning(
        "Imported KSeF invoice differs in rate groups (Firmowid minus KSeF): " <>
          "vat=#{inspect(vat)} net=#{inspect(net)}"
      )

      error(
        :ksef_vat,
        gettext_noop("the recalculated net amount or VAT in rate groups differs from the invoice in KSeF")
      )
    end
  end

  defp group_differences(groups, field, recalculated) do
    groups
    |> Enum.map(&{&1.rates, Decimal.sub(recalculated.(&1.rates), Map.fetch!(&1, field))})
    |> Enum.reject(fn {_rates, difference} ->
      Decimal.compare(Decimal.abs(difference), @rounding_tolerance) != :gt
    end)
    |> Enum.map(fn {rates, difference} -> {rates, Decimal.to_string(difference, :normal)} end)
  end

  # A PLN document has nothing to convert. Any other currency converts at the rates
  # `SetCurrencyRates` saved on the lines (the document's own, the corrected invoice's or NBP's),
  # and each P_14_xW must be its group's VAT at them, give or take the grosz of converting per line.
  defp check_vat_pln(%{currency: "PLN"}, _reference, _vat), do: :ok

  defp check_vat_pln(invoice, reference, %{groups: groups}) do
    pln =
      groups
      |> Enum.reject(&is_nil(&1.vat_pln))
      |> Enum.map(fn group ->
        differences =
          Enum.map(conversions(), fn {name, conversion} ->
            {name, Decimal.sub(group_pln(invoice, reference, group.rates, conversion), group.vat_pln)}
          end)

        {group.rates, differences}
      end)
      |> Enum.reject(fn {_rates, differences} -> accepted?(differences) end)
      |> Enum.map(fn {rates, differences} ->
        {rates,
         Enum.map(differences, fn {name, difference} ->
           {name, Decimal.to_string(difference, :normal)}
         end)}
      end)

    if pln == [] do
      :ok
    else
      Logger.warning(
        "Imported KSeF invoice converts VAT to PLN other than its lines (Firmowid minus KSeF): " <>
          "currency=#{invoice.currency} source=#{invoice.currency_rate_source} pln=#{inspect(pln)} " <>
          "line_rates=#{inspect(Enum.map(invoice.sales_invoice_items, &Decimal.to_string(&1.currency_rate, :normal)))}"
      )

      error(
        :ksef_vat,
        gettext_noop("the invoice in KSeF converts VAT to PLN at other exchange rates than its lines")
      )
    end
  end

  defp accepted?(differences) do
    Enum.any?(differences, fn {_name, difference} ->
      Decimal.compare(Decimal.abs(difference), @rounding_tolerance) != :gt
    end)
  end

  # The lawful ways an issuer converts a rate group's VAT to PLN, each giving the group's P_14_xW
  # as one of them: the group's VAT at its lines' exchange rates (Firmowid's), each line's VAT at
  # its rate, and the VAT of the PLN net, line by line or of the group at one rate.
  defp conversions do
    [
      group_vat: &group_vat_pln/2,
      line_vat: &line_vat_pln/2,
      line_net: &line_net_pln/2,
      group_net: &group_net_pln/2
    ]
  end

  defp group_vat_pln(items, rates), do: items |> at_rates(rates) |> CurrencyRates.vat_in_pln()

  defp line_vat_pln(items, rates) do
    items
    |> at_rates(rates)
    |> Enum.map(&Decimal.round(Decimal.mult(&1.vat_value, &1.currency_rate), 2))
    |> sum()
  end

  defp line_net_pln(items, rates) do
    items
    |> at_rates(rates)
    |> Enum.map(fn item ->
      item.net_value
      |> Decimal.mult(item.currency_rate)
      |> Decimal.round(2)
      |> vat_of_net(item.vat_rate)
    end)
    |> sum()
  end

  defp group_net_pln(items, rates) do
    items
    |> at_rates(rates)
    |> Enum.group_by(&{&1.vat_rate, Decimal.normalize(&1.currency_rate)})
    |> Enum.map(fn {_bucket, items} ->
      items
      |> Enum.map(&Decimal.mult(&1.net_value, &1.currency_rate))
      |> sum()
      |> Decimal.round(2)
      |> vat_of_net(hd(items).vat_rate)
    end)
    |> sum()
  end

  defp vat_of_net(net_pln, vat_rate) do
    net_pln
    |> Decimal.mult(Decimal.div(VatRate.to_numeric(vat_rate), 100))
    |> Decimal.round(2)
  end

  defp at_rates(items, rates), do: Enum.filter(items, &(&1.vat_rate in rates))
  defp sum(decimals), do: Enum.reduce(decimals, Decimal.new(0), &Decimal.add/2)

  defp group_change(invoice, nil, rates, field), do: group_sum(invoice, rates, field)

  defp group_change(invoice, reference, rates, field),
    do: Decimal.sub(group_sum(invoice, rates, field), group_sum(reference, rates, field))

  # A correction's P_14_xW is the difference between the converted states after and before it.
  defp group_pln(invoice, nil, rates, conversion), do: conversion.(invoice.sales_invoice_items, rates)

  defp group_pln(invoice, reference, rates, conversion) do
    before_items =
      CurrencyRates.state_before(reference.sales_invoice_items, invoice.sales_invoice_items)

    Decimal.sub(conversion.(invoice.sales_invoice_items, rates), conversion.(before_items, rates))
  end

  defp group_sum(invoice, rates, field) do
    invoice.sales_invoice_items
    |> Enum.filter(&(&1.vat_rate in rates))
    |> Enum.reduce(Decimal.new(0), &Decimal.add(Map.fetch!(&1, field), &2))
    |> Decimal.round(2)
  end

  defp error(field, message, vars \\ []),
    do: {:error, InvalidArgument.exception(field: field, message: message, vars: vars)}
end
