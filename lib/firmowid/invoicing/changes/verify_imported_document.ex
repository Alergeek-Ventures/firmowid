defmodule Firmowid.Invoicing.Changes.VerifyImportedDocument do
  @moduledoc """
  Rejects an imported invoice whose saved state does not reproduce the KSeF document.

  Firmowid recalculates totals from line net values, keeps a correction's complete
  state after it and converts a foreign-currency invoice's VAT at its lines' exchange rates.
  Once the import is saved, its gross total (for a correction, the change from the
  state before it) must round to the document's `P_15`, each rate group's net and VAT must
  match its `P_13_x` and `P_14_x`, its VAT in PLN must match `P_14_xW` at the lines' rates,
  and a correction that lists lines must list exactly the lines of that earlier state before it.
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

  require Logger

  # How far a rate group's net, VAT or PLN VAT may differ from the document.
  @rounding_tolerance Decimal.new("0.01")

  @doc """
  Compares the saved invoice with the `ksef_gross_total`, `ksef_vat` and
  `corrected_lines` arguments.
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

      corrected_lines = Ash.Changeset.get_argument(changeset, :corrected_lines)
      gross_total = Ash.Changeset.get_argument(changeset, :ksef_gross_total)
      vat = Ash.Changeset.get_argument(changeset, :ksef_vat)

      with :ok <- check_lines(reference, corrected_lines),
           :ok <- check_total(invoice, reference, gross_total),
           :ok <- check_vat_groups(invoice, reference, vat),
           :ok <- check_vat_pln(invoice, reference, vat) do
        {:ok, invoice}
      end
    end)
  end

  defp check_lines(nil, _lines), do: :ok
  # A correction that changes no line lists none; it keeps the lines of the state it corrects.
  defp check_lines(_reference, nil), do: :ok

  # The lines a correction lists before it must be the state it corrects in Firmowid.
  defp check_lines(reference, lines) do
    if line_values(reference.sales_invoice_items, & &1.net_value) == line_values(lines, & &1.net),
      do: :ok,
      else:
        error(
          :corrected_lines,
          gettext_noop("the items before correction differ from the invoice being corrected in Firmowid")
        )
  end

  defp line_values(lines, net) do
    lines
    |> Enum.map(&{&1 |> net.() |> Decimal.round(2) |> Decimal.to_string(:normal), &1.vat_rate})
    |> Enum.sort()
  end

  defp check_total(invoice, reference, gross_total) do
    if Decimal.equal?(
         Decimal.round(difference(invoice, reference, :gross_value), 2),
         gross_total
       ),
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
      |> group_differences(:vat_pln, &group_pln(invoice, reference, &1))

    if pln == [] do
      :ok
    else
      Logger.warning(
        "Imported KSeF invoice converts VAT at other rates than its lines: " <>
          "currency=#{invoice.currency} source=#{invoice.currency_rate_source} pln=#{inspect(pln)} " <>
          "line_rates=#{inspect(Enum.map(invoice.sales_invoice_items, &Decimal.to_string(&1.currency_rate, :normal)))}"
      )

      error(
        :ksef_vat,
        gettext_noop("the invoice in KSeF converts VAT to PLN at other exchange rates than its lines")
      )
    end
  end

  defp group_change(invoice, nil, rates, field), do: group_sum(invoice, rates, field)

  defp group_change(invoice, reference, rates, field),
    do: Decimal.sub(group_sum(invoice, rates, field), group_sum(reference, rates, field))

  # A correction's P_14_xW is the difference between the converted states after and before it.
  defp group_pln(invoice, nil, rates), do: items_pln(invoice.sales_invoice_items, rates)

  defp group_pln(invoice, reference, rates) do
    before_items =
      CurrencyRates.state_before(reference.sales_invoice_items, invoice.sales_invoice_items)

    Decimal.sub(items_pln(invoice.sales_invoice_items, rates), items_pln(before_items, rates))
  end

  defp items_pln(items, rates), do: items |> Enum.filter(&(&1.vat_rate in rates)) |> CurrencyRates.vat_in_pln()

  defp group_sum(invoice, rates, field) do
    invoice.sales_invoice_items
    |> Enum.filter(&(&1.vat_rate in rates))
    |> Enum.reduce(Decimal.new(0), &Decimal.add(Map.fetch!(&1, field), &2))
    |> Decimal.round(2)
  end

  defp difference(invoice, nil, field), do: Map.fetch!(invoice, field)

  defp difference(invoice, reference, field), do: Decimal.sub(Map.fetch!(invoice, field), Map.fetch!(reference, field))

  defp error(field, message, vars \\ []),
    do: {:error, InvalidArgument.exception(field: field, message: message, vars: vars)}
end
