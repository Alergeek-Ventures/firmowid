defmodule Firmowid.Invoicing.Changes.VerifyImportedDocument do
  @moduledoc """
  Rejects an imported invoice whose saved state does not reproduce the KSeF document.

  Firmowid recalculates totals from line net values, keeps a correction's complete
  state after it and converts a foreign-currency invoice's VAT at its lines' exchange rates.
  Once the import is saved, its gross total must equal the document's `P_15`, each rate group's
  net and VAT must match its `P_13_x` and `P_14_x`, and its VAT in PLN must be `P_14_xW`
  converted from its lines in one of the lawful ways (`conversions/0`). What the document leaves
  out is subtracted first: a correction's change between the rounded states after and before it,
  and a settlement invoice's advances at their state when KSeF stored it, which its lines include
  and its totals do not.
  A correction of an advance invoice or of a settlement invoice also states the amount due before
  it (P_15ZK), which must be the advance paid or, after the settlement's charges and deductions,
  what was left to pay.
  A group's net, VAT and PLN VAT may differ by one grosz: issuers round amounts and convert
  VAT per line or per group, and both are lawful. The gross total of a correction or a settlement
  invoice may then differ by a grosz per rate group with VAT too, as the issuer rounds the VAT of
  what it changes, or of what is left to pay, rather than of the states Firmowid subtracts.
  `Firmowid.Invoicing.Changes.MatchStatedAmountDue` then gives a settlement invoice the amount due
  its document states.
  A collective correction states its part of an advance without VAT rates. A settlement of such an
  advance is therefore compared on the totals of its rate groups' net and VAT, a grosz off per
  group, and keeps the VAT in PLN its document states without a comparison.
  Otherwise the error rolls the import back and a warning logs what differed: each rate
  group's difference and the exchange rates, not the document's totals. A difference
  equals a group's amount only when Firmowid has nothing in that group.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias Firmowid.Invoicing.CurrencyRates
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoiceChain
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
          [
            :gross_value,
            :reference_invoice,
            corrected_invoice: [:ksef_invoice_kind, :settlement_charges, :settlement_deductions],
            sales_invoice_items: [:net_value, :vat_value],
            settlement_entries: [
              advance_invoice: [
                :gross_value,
                :stated_vat_pln,
                sales_invoice_items: [:net_value, :vat_value],
                corrections: [
                  :gross_value,
                  :stated_vat_pln,
                  sales_invoice_items: [:net_value, :vat_value]
                ],
                collective_correction_shares: [:correction]
              ]
            ]
          ],
          opts
        )

      reference =
        invoice.reference_invoice &&
          Ash.load!(
            invoice.reference_invoice,
            [:gross_value, sales_invoice_items: [:net_value, :vat_value]],
            opts
          )

      # The documents whose amounts the document's totals state without.
      advances = settled_advances(invoice)
      shares = settled_shares(invoice)
      subtracted = if advances == [], do: List.wrap(reference), else: advances

      gross_total = Ash.Changeset.get_argument(changeset, :ksef_gross_total)
      vat = Ash.Changeset.get_argument(changeset, :ksef_vat)

      with :ok <-
             check_total(
               invoice,
               subtracted,
               shares,
               gross_total,
               total_tolerance(invoice, subtracted, vat)
             ),
           :ok <- check_vat_groups(invoice, subtracted, shares, vat),
           :ok <- check_vat_pln(invoice, reference, advances, shares, vat),
           :ok <- check_amount_before(invoice, reference, amount_before(changeset)) do
        {:ok, invoice}
      end
    end)
  end

  defp amount_before(changeset), do: Ash.Changeset.get_argument(changeset, :ksef_amount_before)

  # P_15ZK is the amount due before the correction: the advance an advance invoice documents, or
  # what a settlement invoice left to pay once its own charges and deductions apply. A correction
  # of another document than the amount belongs to, or one standing on its own, states no state
  # before it that Firmowid holds.
  defp check_amount_before(_invoice, _reference, nil), do: :ok

  defp check_amount_before(invoice, reference, amount) do
    case amount_before(invoice, reference) do
      nil ->
        :ok

      expected ->
        if Decimal.equal?(Decimal.round(amount, 2), expected),
          do: :ok,
          else:
            error(
              :ksef_amount_before,
              gettext_noop("the amount before the correction differs from the invoice being corrected in Firmowid")
            )
    end
  end

  defp amount_before(%{ksef_invoice_kind: :kor_advance, corrected_invoice: %{ksef_invoice_kind: :advance}}, reference),
    do: Decimal.round(reference.gross_value, 2)

  defp amount_before(
         %{
           ksef_invoice_kind: :kor_settlement,
           corrected_invoice: %{
             ksef_invoice_kind: :settlement,
             settlement_charges: charges,
             settlement_deductions: deductions
           }
         },
         reference
       ) do
    reference.gross_value
    |> Decimal.round(2)
    |> Decimal.add(charges)
    |> Decimal.sub(deductions)
  end

  defp amount_before(_invoice, _reference), do: nil

  # A settlement invoice's lines are the whole order, while its totals leave out the advances it
  # settles and each deduction names one.
  defp settled_advances(%{settlement_entries: entries} = invoice) do
    for %{advance_invoice: %SalesInvoice{} = advance} <- entries,
        do: SalesInvoiceChain.settled_state(advance, invoice)
  end

  # What collective corrections changed in those advances.
  defp settled_shares(%{settlement_entries: entries} = invoice) do
    for %{advance_invoice: %SalesInvoice{} = advance} <- entries,
        share <- SalesInvoiceChain.settled_shares(advance, invoice),
        do: share
  end

  # A correction states the change it makes, and KSeF rounds the gross of each state before
  # subtracting them, so each side is rounded first.
  defp check_total(invoice, subtracted, shares, gross_total, tolerance) do
    change =
      subtracted
      |> Enum.map(&Decimal.round(&1.gross_value, 2))
      |> Enum.concat(Enum.map(shares, & &1.gross))
      |> Enum.reduce(Decimal.round(invoice.gross_value, 2), &Decimal.sub(&2, &1))

    if within?(Decimal.sub(change, gross_total), tolerance),
      do: :ok,
      else:
        error(
          :ksef_gross_total,
          gettext_noop("the recalculated gross amount differs from the invoice in KSeF")
        )
  end

  # An invoice standing on its own states its whole gross exactly. A correction listing only the
  # lines it changes may state the VAT of their change, and a settlement invoice the VAT of its
  # lines rounded one by one, so its gross total may differ by the grosz each group's VAT may.
  defp total_tolerance(_invoice, [], _vat), do: Decimal.new(0)

  defp total_tolerance(invoice, subtracted, %{groups: groups}), do: groups_tolerance(groups, [invoice | subtracted])

  # A grosz for each of the rate groups the documents have lines in.
  defp groups_tolerance(groups, documents) do
    rates = for document <- documents, item <- document.sales_invoice_items, do: item.vat_rate

    Decimal.mult(
      @rounding_tolerance,
      Enum.count(groups, &Enum.any?(&1.rates, fn rate -> rate in rates end))
    )
  end

  # Each P_14_x is its rate group's VAT rounded to the grosz; for a correction, the change
  # between the rounded groups after and before it. Rounding the net of each gross-priced line
  # instead moves a grosz between a group's net and VAT while its gross stays the same.
  defp check_vat_groups(invoice, subtracted, shares, %{groups: groups, net_groups: net_groups}) do
    vat =
      groups
      |> group_differences(:vat, &group_change(invoice, subtracted, &1, :vat_value))
      |> unexplained(Enum.map(shares, & &1.vat), groups_tolerance(groups, [invoice | subtracted]))

    net =
      net_groups
      |> group_differences(:net, &group_change(invoice, subtracted, &1, :net_value))
      |> unexplained(
        Enum.map(shares, & &1.net),
        groups_tolerance(net_groups, [invoice | subtracted])
      )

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

  defp group_differences(groups, field, recalculated),
    do: Enum.map(groups, &{&1.rates, Decimal.sub(recalculated.(&1.rates), Map.fetch!(&1, field))})

  # The differences rounding does not explain. A share has no rate to subtract it from a group at,
  # so with one only the sum of the groups is compared.
  defp unexplained(differences, [], _groups_tolerance) do
    differences
    |> Enum.reject(fn {_rates, difference} -> within?(difference) end)
    |> stringify()
  end

  defp unexplained(differences, shares, groups_tolerance) do
    total = differences |> Enum.map(&elem(&1, 1)) |> sum() |> Decimal.sub(sum(shares))
    if within?(total, groups_tolerance), do: [], else: stringify(total: total)
  end

  # A PLN document has nothing to convert. Any other currency converts at the rates
  # `SetCurrencyRates` saved on the lines (the document's own, the corrected invoice's or NBP's),
  # and each P_14_xW must be its group's VAT at them, give or take the grosz of converting per line.
  defp check_vat_pln(%{currency: "PLN"}, _reference, _advances, _shares, _vat), do: :ok

  # A share's VAT has no rate group to convert in.
  defp check_vat_pln(_invoice, _reference, _advances, [_ | _], _vat), do: :ok

  # A settlement invoice states only what is left to pay after the advances it settles, and art.
  # 31a converts that remainder at its own lines' rates, so its P_14_xW need not be its lines' VAT
  # less each advance's converted the same way.
  defp check_vat_pln(invoice, _reference, [_ | _] = advances, [], %{groups: groups}) do
    pln =
      groups
      |> Enum.reject(&(is_nil(&1.vat_pln) or settled_group_pln?(invoice, advances, &1)))
      |> Enum.map(fn group ->
        {group.rates, stringify(settled_group_differences(invoice, advances, group))}
      end)

    if pln == [] do
      :ok
    else
      Logger.warning(
        "Imported KSeF settlement invoice converts VAT to PLN other than its lines " <>
          "(Firmowid minus KSeF): currency=#{invoice.currency} pln=#{inspect(pln)}"
      )

      error(
        :ksef_vat,
        gettext_noop("the invoice in KSeF converts VAT to PLN at other exchange rates than its lines")
      )
    end
  end

  defp check_vat_pln(invoice, reference, [], [], %{groups: groups}) do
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
      |> Enum.map(fn {rates, differences} -> {rates, stringify(differences)} end)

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

  # The remainder's VAT in PLN, as the document may state it: its lines' VAT less each advance's,
  # converted the same lawful way, or the remainder's VAT in the invoice's currency at one of its
  # own lines' rates.
  defp settled_group_pln?(invoice, advances, group) do
    invoice
    |> settled_group_differences(advances, group)
    |> Enum.any?(fn {_name, difference} -> within?(difference) end)
  end

  defp settled_group_differences(invoice, advances, group) do
    converted =
      Enum.map(conversions(), fn {name, conversion} ->
        remainder =
          advances
          |> Enum.map(&advance_pln(&1, group, conversion))
          |> Enum.reduce(
            conversion.(invoice.sales_invoice_items, group.rates),
            &Decimal.sub(&2, &1)
          )

        {name, Decimal.sub(remainder, group.vat_pln)}
      end)

    remainder_vat = group_change(invoice, advances, group.rates, :vat_value)

    at_own_rates =
      for rate <- own_rates(invoice, group.rates) do
        {{:rate, rate}, Decimal.sub(Decimal.round(Decimal.mult(remainder_vat, rate), 2), group.vat_pln)}
      end

    converted ++ at_own_rates
  end

  # An advance states its VAT in PLN itself when it converts one, and its lines convert like the
  # invoice's otherwise. A correction states only its change, so a corrected advance converts the
  # lines of its state.
  defp advance_pln(advance, group, conversion) do
    stated =
      if SalesInvoice.correction?(advance),
        do: nil,
        else: advance.stated_vat_pln && Map.get(advance.stated_vat_pln, group.field)

    stated || conversion.(advance.sales_invoice_items, group.rates)
  end

  defp own_rates(invoice, rates) do
    invoice.sales_invoice_items
    |> at_rates(rates)
    |> Enum.map(& &1.currency_rate)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq_by(&Decimal.normalize/1)
  end

  defp stringify(differences) do
    Enum.map(differences, fn {name, difference} ->
      {name, Decimal.to_string(difference, :normal)}
    end)
  end

  defp within?(difference, tolerance \\ @rounding_tolerance),
    do: Decimal.compare(Decimal.abs(difference), tolerance) != :gt

  defp accepted?(differences), do: Enum.any?(differences, fn {_name, difference} -> within?(difference) end)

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

  # A correction's P_14_xW is the difference between the converted states after and before it.
  defp group_pln(invoice, nil, rates, conversion), do: conversion.(invoice.sales_invoice_items, rates)

  defp group_pln(invoice, reference, rates, conversion) do
    before_items =
      CurrencyRates.state_before(reference.sales_invoice_items, invoice.sales_invoice_items)

    Decimal.sub(conversion.(invoice.sales_invoice_items, rates), conversion.(before_items, rates))
  end

  defp group_change(invoice, subtracted, rates, field) do
    subtracted
    |> Enum.map(&group_sum(&1, rates, field))
    |> Enum.reduce(group_sum(invoice, rates, field), &Decimal.sub(&2, &1))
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
