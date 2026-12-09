defmodule Firmowid.Invoicing.Changes.VerifyImportedDocument do
  @moduledoc """
  Rejects an imported invoice whose saved state does not reproduce the KSeF document.

  Firmowid recalculates totals from line net values, keeps a correction's complete
  state after it and converts a foreign-currency invoice's VAT at its own NBP rate.
  Once the import is saved, its gross total (for a correction, the change from the
  state before it) must round to the document's `P_15`, each rate group's net and VAT must
  match its `P_13_x` and `P_14_x`, a foreign currency must have an NBP rate and the
  document must convert that VAT to PLN (`P_14_xW`, `KursWaluty`) at it, and a correction
  that lists lines must list exactly the lines of that earlier state before it.
  A group's net, VAT and PLN VAT may differ by one grosz: issuers round amounts and convert
  VAT per line or per group, and both are lawful.
  Otherwise the error rolls the import back and a warning logs what differed: each rate
  group's difference and the exchange rates, not the document's totals. A difference
  equals a group's amount only when Firmowid has nothing in that group.
  """
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Changes.InvalidArgument
  alias Firmowid.Currencies.NbpApiClient
  alias Firmowid.Invoicing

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

  # A PLN document has nothing to convert. Any other currency needs the NBP rate Firmowid
  # shows on the PDF, and the document must convert at it: each P_14_xW is its group's VAT
  # at that rate, give or take the grosz of converting per line, and any rate stated on a line
  # is exactly that rate.
  defp check_vat_pln(%{currency: "PLN"}, _reference, _vat), do: :ok

  defp check_vat_pln(invoice, reference, %{groups: groups, line_rates: line_rates}) do
    date = Invoicing.get_currency_conversion_date(invoice.issue_date, invoice.sale_date)

    case NbpApiClient.get_exchange_rate(invoice.currency, date) do
      {:ok, %{rate: rate, effective_date: effective_date}} ->
        rate = Decimal.from_float(rate)

        pln =
          groups
          |> Enum.reject(&is_nil(&1.vat_pln))
          |> group_differences(:vat_pln, &group_pln(invoice, reference, &1, rate))

        if pln == [] and Enum.all?(line_rates, &Decimal.equal?(&1, rate)) do
          :ok
        else
          # Each group's P_14_xW divided by its P_14_x shows the rate the document used.
          document_rates =
            for %{vat_pln: %Decimal{} = vat_pln, vat: vat} <- groups,
                not Decimal.equal?(vat, 0),
                do: vat_pln |> Decimal.div(vat) |> Decimal.round(4) |> Decimal.to_string(:normal)

          Logger.warning(
            "Imported KSeF invoice converts VAT at another rate than NBP: " <>
              "currency=#{invoice.currency} nbp_table_date=#{effective_date} " <>
              "nbp_rate=#{Decimal.to_string(rate, :normal)} pln=#{inspect(pln)} " <>
              "document_rates=#{inspect(document_rates)} " <>
              "line_rates=#{inspect(Enum.map(line_rates, &Decimal.to_string(&1, :normal)))}"
          )

          error(
            :ksef_vat,
            gettext_noop("the invoice in KSeF converts VAT to PLN using a different exchange rate than NBP")
          )
        end

      # NBP's table A has no rate for this currency, so Firmowid cannot show its conversion.
      {:error, {:no_rates_found, _currency, _date}} ->
        error(:ksef_vat, gettext_noop("NBP does not publish an exchange rate for %{currency}"),
          currency: invoice.currency
        )

      {:error, reason} ->
        raise "NBP exchange rate unavailable for #{invoice.currency} on #{date}: #{inspect(reason)}"
    end
  end

  defp group_change(invoice, nil, rates, field), do: group_sum(invoice, rates, field)

  defp group_change(invoice, reference, rates, field),
    do: Decimal.sub(group_sum(invoice, rates, field), group_sum(reference, rates, field))

  # A correction's P_14_xW is the difference between the converted states after and before it.
  defp group_pln(invoice, nil, rates, rate), do: to_pln(group_sum(invoice, rates, :vat_value), rate)

  defp group_pln(invoice, reference, rates, rate),
    do:
      Decimal.sub(
        to_pln(group_sum(invoice, rates, :vat_value), rate),
        to_pln(group_sum(reference, rates, :vat_value), rate)
      )

  defp group_sum(invoice, rates, field) do
    invoice.sales_invoice_items
    |> Enum.filter(&(&1.vat_rate in rates))
    |> Enum.reduce(Decimal.new(0), &Decimal.add(Map.fetch!(&1, field), &2))
    |> Decimal.round(2)
  end

  defp to_pln(vat, rate), do: vat |> Decimal.mult(rate) |> Decimal.round(2)

  defp difference(invoice, nil, field), do: Map.fetch!(invoice, field)

  defp difference(invoice, reference, field), do: Decimal.sub(Map.fetch!(invoice, field), Map.fetch!(reference, field))

  defp error(field, message, vars \\ []),
    do: {:error, InvalidArgument.exception(field: field, message: message, vars: vars)}
end
