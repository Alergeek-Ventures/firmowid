defmodule Firmowid.Taxes.Forecast.Corrections do
  @moduledoc """
  What a sales correction changes: the difference of one of its amounts against
  the state the invoice had before it, and the day it counts on.
  """

  alias Firmowid.Invoicing.SalesInvoice

  @doc """
  Returns how much `field` (`:vat_value` or `:net_value`) of a correction
  differs from the invoice it corrects, or from the correction before it.

  The correction needs `corrected_invoice` loaded with its `corrections`, and
  all of them the `field`.
  """
  @spec change(SalesInvoice.t(), :vat_value | :net_value) :: Decimal.t()
  def change(correction, field), do: Decimal.sub(value(correction, field), value(state_before(correction), field))

  @doc """
  Returns the state a correction changes: the issued correction before it, or the invoice it
  corrects. The correction needs `corrected_invoice` loaded with its `corrections`.
  """
  @spec state_before(SalesInvoice.t()) :: SalesInvoice.t()
  def state_before(%{corrected_invoice: corrected} = correction) do
    corrected.corrections
    |> Enum.take_while(&(&1.id != correction.id))
    |> Enum.filter(& &1.invoice_number)
    |> List.last(corrected)
  end

  @doc """
  Returns the day a correction counts on: the corrected invoice's sale date when its document
  says it takes effect on the corrected invoice's date (TypKorekty 1), its own issue date
  otherwise.

  A forecast reads one year's documents, so a correction of an invoice from another year keeps
  its issue date rather than fall out of both years; so does a correction of a cash accounting
  invoice, whose VAT counts on its payments rather than its sale date. A collective correction
  has no one invoice to take a date from, so it keeps its issue date too.
  """
  @spec date(SalesInvoice.t()) :: Date.t()
  def date(%{correction_effect: :original_date, corrected_invoice: nil} = correction), do: correction.issue_date

  def date(%{correction_effect: :original_date, corrected_invoice: corrected} = correction) do
    if corrected.is_cash_account or corrected.sale_date.year != correction.issue_date.year,
      do: correction.issue_date,
      else: corrected.sale_date
  end

  def date(correction), do: correction.issue_date

  # An invoice without lines has nothing to sum.
  defp value(invoice, field), do: Map.fetch!(invoice, field) || Decimal.new(0)
end
