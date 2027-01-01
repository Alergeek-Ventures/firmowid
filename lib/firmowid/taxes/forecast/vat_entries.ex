defmodule Firmowid.Taxes.Forecast.VatEntries do
  @moduledoc """
  Turns the company's invoices into the entries VAT is computed from
  (`Firmowid.Taxes.Forecast.Vat`): the VAT of each document in PLN, on the day
  it counts.

  Sales invoices count on their sale date, a settlement invoice without the VAT
  its advances already paid, a correction as the change it makes on its issue
  date, or on the corrected invoice's sale date when its document says so. Cost
  invoices count on the latest of their sale date, issue date and the day KSeF
  stored them in Poland. Cash accounting moves an invoice to the days of its linked bank
  transfers; an invoice in another currency uses the VAT its document states in
  PLN, or converts at its lines' exchange rates when it states none. A refund from the tax office is an incoming skipped transfer.
  See `Firmowid.Taxes.TaxYear.Actions.Forecast` for the rules and simplifications.
  """

  import Firmowid.Invoicing.SalesInvoice, only: [is_correction_kind: 1]

  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CurrencyRates
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Taxes.Forecast.Corrections
  alias Firmowid.Taxes.Forecast.PublicOffices
  alias Firmowid.Taxes.Forecast.SettledAdvances
  alias Firmowid.Taxes.Forecast.Vat

  @doc """
  Builds the entries of the sales invoices, and of the cost invoices with a
  known VAT amount, of a VAT payer; `cash_accounting_costs?` is whether the
  company uses cash accounting for costs.
  """
  @spec build([struct()], [struct()], boolean()) :: [Vat.entry()]
  def build(sales_invoices, cost_invoices, cash_accounting_costs?) do
    Enum.flat_map(sales_invoices, &output_entries/1) ++
      Enum.flat_map(
        Enum.filter(cost_invoices, & &1.vat_amount),
        &input_entries(&1, cash_accounting_costs?)
      )
  end

  @doc """
  Counts the sales invoices under the margin scheme (art. 119 and 120) whose VAT falls within any of
  the ranges of days: on the days `build/3` would count it, so under cash accounting when they are
  paid. They state no VAT on the margin, so they bring none to the forecast.
  """
  @spec margin_scheme_count([struct()], [Date.Range.t()]) :: non_neg_integer()
  def margin_scheme_count(sales_invoices, ranges) do
    Enum.count(sales_invoices, fn invoice ->
      invoice.margin_scheme != nil and
        Enum.any?(margin_scheme_dates(invoice), fn date -> Enum.any?(ranges, &(date in &1)) end)
    end)
  end

  defp margin_scheme_dates(%{ksef_invoice_kind: kind} = correction) when is_correction_kind(kind),
    do: [Corrections.date(correction)]

  defp margin_scheme_dates(invoice) do
    if counted_when_paid?(invoice),
      do: paid_dates(invoice),
      else: [invoice.sale_date]
  end

  # The days of the transfers that pay some of the invoice, and not only what a correction added.
  defp paid_dates(invoice) do
    gross = gross_after_advances(invoice) || Decimal.new(0)

    for %{amount: part, date: date} <-
          paid_entries(:output, gross, gross, invoice.currency, paid_parts(invoice)),
        not Decimal.eq?(part, 0),
        do: date
  end

  @doc """
  Builds the refund entries of the skipped transactions: incoming transfers from
  a tax office ("Urząd Skarbowy" as the debtor, in any letter case and with or
  without Polish diacritics) whose title mentions VAT, on their booking date.
  The tax office pays in PLN.
  """
  @spec refunds([struct()]) :: [Vat.entry()]
  def refunds(skipped_transactions) do
    for transaction <- skipped_transactions,
        Money.positive?(transaction.amount),
        PublicOffices.tax_office?(transaction.debtor_name),
        vat_title?(transaction.remittance_information_unstructured) do
      %{
        side: :refund,
        amount: Money.to_decimal(transaction.amount),
        date: transaction.booking_date
      }
    end
  end

  defp vat_title?(title), do: Regex.match?(~r/\bvat\b/, PublicOffices.plain(title))

  @doc "Returns the day a cost invoice's VAT counts on: the latest of its sale, issue and KSeF storage dates."
  @spec cost_date(struct()) :: Date.t()
  def cost_date(%{ksef_permanent_storage_date: nil} = invoice),
    do: Enum.max([invoice.sale_date, invoice.issue_date], Date)

  def cost_date(%{ksef_permanent_storage_date: stored_at} = invoice),
    do: Enum.max([invoice.sale_date, invoice.issue_date, LocalDate.of(stored_at)], Date)

  # A collective correction has no single corrected invoice to compare with. Its own lines are
  # the VAT differences it divides among the invoices it corrects.
  defp output_entries(%{ksef_invoice_kind: kind, corrected_invoice: nil} = correction) when is_correction_kind(kind) do
    change =
      if correction.currency == "PLN", do: vat_value(correction), else: vat_in_pln(correction)

    [%{side: :output, amount: change, date: Corrections.date(correction)}]
  end

  defp output_entries(%{ksef_invoice_kind: kind} = correction) when is_correction_kind(kind) do
    change =
      cond do
        correction.currency == "PLN" ->
          Corrections.change(correction, :vat_value)

        # A document that states its VAT in PLN states the change itself.
        correction.stated_vat_pln ->
          vat_in_pln(correction)

        true ->
          Decimal.sub(vat_in_pln(correction), vat_in_pln(state_before(correction)))
      end

    [%{side: :output, amount: change, date: Corrections.date(correction)}]
  end

  defp output_entries(invoice) do
    vat = output_vat(invoice)

    if counted_when_paid?(invoice),
      do:
        paid_entries(
          :output,
          vat,
          gross_after_advances(invoice),
          invoice.currency,
          paid_parts(invoice)
        ),
      else: [%{side: :output, amount: vat, date: invoice.sale_date}]
  end

  # A settlement invoice its advances cover has nothing left to pay by transfer, so its VAT counts
  # on its sale date even under cash accounting.
  defp counted_when_paid?(invoice) do
    gross = gross_after_advances(invoice)
    fully_advanced? = not is_nil(gross) and Decimal.eq?(gross, 0)

    invoice.is_cash_account and not fully_advanced?
  end

  # A transfer that pays several invoices counts here with this one's part only.
  defp paid_parts(invoice) do
    parts = Map.new(invoice.transactions_join_assoc, &{&1.transaction_id, &1.amount})
    Enum.map(invoice.transactions, &%{&1 | amount: parts[&1.id] || &1.amount})
  end

  # A settlement invoice's lines are the whole order, but the advances it settles already paid
  # their VAT as documents of their own, so only the remainder counts here.
  defp output_vat(%{currency: "PLN"} = invoice) do
    subtract_advances(vat_value(invoice), invoice, &vat_value/1)
  end

  # A document stating its VAT in PLN states the remainder itself.
  defp output_vat(%{stated_vat_pln: stated} = invoice) when is_map(stated), do: vat_in_pln(invoice)

  defp output_vat(invoice) do
    if SettledAdvances.linked(invoice) == [],
      do: vat_in_pln(invoice),
      else: remainder_vat_pln(invoice)
  end

  # Art. 31a converts what is left to pay at the settlement invoice's own rates, unlike the advances
  # converted at theirs.
  defp remainder_vat_pln(invoice) do
    vat = vat_value(invoice)

    if Decimal.eq?(vat, 0) do
      Decimal.new(0)
    else
      remainder = subtract_advances(vat, invoice, &vat_value/1)

      invoice
      |> vat_in_pln()
      |> Decimal.mult(remainder)
      |> Decimal.div(vat)
      |> Decimal.round(2)
    end
  end

  defp gross_after_advances(%{gross_value: nil}), do: nil

  # The deductions leave the amount due the document states, to the grosz.
  defp gross_after_advances(invoice) do
    for %{advance_invoice: advance, amount: amount} <- Map.get(invoice, :settlement_entries, []),
        not is_nil(advance),
        reduce: invoice.gross_value do
      gross -> Decimal.sub(gross, amount)
    end
  end

  defp subtract_advances(amount, invoice, advance_amount) do
    Enum.reduce(SettledAdvances.linked(invoice), amount, fn advance, sum ->
      Decimal.sub(sum, advance_amount.(advance))
    end)
  end

  # A linked correction is settled with its invoice and has no transfers of its own, and an
  # invoice covered by its advances or an earlier overpayment leaves nothing to pay.
  defp input_entries(%{original_invoice: nil, amount: amount} = invoice, true) do
    gross = amount |> Money.to_decimal() |> Decimal.abs()

    if Decimal.eq?(gross, 0) or CostInvoice.overpaid_earlier?(invoice) do
      input_entries(invoice, false)
    else
      currency = Atom.to_string(Money.to_currency_code(amount))
      paid_entries(:input, invoice.vat_amount, gross, currency, paid_cost_parts(invoice))
    end
  end

  defp input_entries(invoice, _cash_accounting?),
    do: [%{side: :input, amount: invoice.vat_amount, date: cost_date(invoice)}]

  # A transfer that pays several invoices counts here with this one's part only. One for this invoice alone
  # counts whole, though its link may state less: `gross` also holds what was paid before the issue.
  defp paid_cost_parts(invoice) do
    for transaction <- invoice.transactions do
      with [_first, _second | _others] = links <- transaction.cost_invoices_join_assoc,
           %{amount: %Money{} = part} <- Enum.find(links, &(&1.cost_invoice_id == invoice.id)) do
        %{transaction | amount: part}
      else
        _whole -> transaction
      end
    end
  end

  # A transfer in another currency cannot be compared with the amount, so it pays all that is left.
  defp paid_entries(side, vat, gross, currency, transactions) do
    if Decimal.eq?(vat, 0) do
      []
    else
      payments =
        Enum.map(transactions, fn %{amount: paid, booking_date: date} ->
          if Atom.to_string(Money.to_currency_code(paid)) == currency,
            do: {date, paid |> Money.to_decimal() |> Decimal.abs()},
            else: {date, gross}
        end)

      for {date, part} <- Vat.on_payment(vat, gross, payments),
          do: %{side: side, amount: part, date: date}
    end
  end

  # An invoice without lines has no VAT to sum.
  defp vat_value(invoice), do: invoice.vat_value || Decimal.new(0)

  # A document stating its VAT in PLN shows that amount, converted no further.
  defp vat_in_pln(%{stated_vat_pln: stated}) when is_map(stated),
    do: stated |> Map.values() |> Enum.reduce(Decimal.new(0), &Decimal.add/2)

  defp vat_in_pln(invoice), do: CurrencyRates.vat_in_pln(invoice.sales_invoice_items)

  # The state a correction corrects. When the correction converts at that state's rates, the state
  # keeps the PLN VAT its document states for itself. A corrected correction states its own change,
  # not the state's amount, so only the invoice it ultimately corrects has one to keep.
  defp state_before(correction) do
    before = Corrections.state_before(correction)
    before_items = before.sales_invoice_items

    stated =
      if not SalesInvoice.correction?(before) and
           CurrencyRates.same_rate?(before_items, correction.sales_invoice_items),
         do: before.stated_vat_pln

    %{
      sales_invoice_items: CurrencyRates.state_before(before_items, correction.sales_invoice_items),
      stated_vat_pln: stated
    }
  end
end
