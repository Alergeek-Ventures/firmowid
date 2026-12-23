defmodule Firmowid.Invoicing.Actions.CancelInvoice do
  @moduledoc """
  Cancels a VAT invoice KSeF accepted, or one issued outside KSeF, by issuing a correction in the
  FK series that keeps the latest effective items with zero quantities.

  The correction stays outside KSeF when the invoice and all its corrections did and the law still
  allows it (`Firmowid.Ksef.Obligation`); otherwise it goes to KSeF.
  """

  use Ash.Resource.Actions.Implementation

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CorrectionReason
  alias Firmowid.Ksef.Obligation
  alias Firmowid.LocalDate

  # Only what the cancelling correction states itself: the items it zeroes and the dates and
  # kind it keeps. Everything else comes from the corrected invoice through
  # `Changes.PrepareCorrection`, which owns the fields a correction copies.
  # The buyer and the third parties tell whether it may stay outside KSeF.
  @cancelled_snapshot_load [
    :sales_invoice_items,
    :sale_date,
    :due_date,
    :invoice_type,
    :buyer_type,
    :buyer_id,
    :buyer_country,
    :third_parties
  ]

  @impl true
  def run(input, _opts, context) do
    opts = Ash.Context.to_opts(context)

    invoice =
      SalesInvoice
      |> Ash.get!(input.arguments.invoice_id, opts)
      |> Ash.load!([:effective_snapshot, :is_cancellable, :corrections, :third_parties], opts)

    if invoice.is_cancellable do
      latest = Ash.load!(invoice.effective_snapshot, @cancelled_snapshot_load, opts)

      issue_date = LocalDate.today()

      # Get next FK-series number
      {:ok, invoice_number} =
        issue_date
        |> SalesInvoice.input_to_get_next_number("FK", nil, opts)
        |> Ash.run_action(opts)

      zeroed_items =
        Enum.map(latest.sales_invoice_items, fn item ->
          item
          |> Map.take([:index, :name, :unit, :unit_price, :discount, :vat_rate, :gtu, :annex_15])
          |> Map.put(:quantity, Decimal.new(0))
          |> Map.put(:discount, nil)
        end)

      correction_reason =
        Ash.ActionInput.get_argument(input, :correction_reason) ||
          CorrectionReason.cancellation(latest.invoice_type)

      Ash.create(
        SalesInvoice,
        %{
          original_invoice_id: invoice.id,
          invoice_number: invoice_number,
          issue_date: issue_date,
          sale_date: latest.sale_date,
          due_date: latest.due_date,
          correction_reason: correction_reason,
          sales_invoice_items: zeroed_items,
          confirm_corrected_buyer_vat_id: input.arguments.confirm_corrected_buyer_vat_id,
          outside_ksef: outside_ksef?(invoice, latest)
        },
        Keyword.put(opts, :action, :correct)
      )
    else
      {:error, "can only cancel a VAT invoice KSeF accepted or one issued outside KSeF, not cancelled yet"}
    end
  end

  # Only an invoice issued outside KSeF has its private buyer confirmed.
  defp outside_ksef?(%{ksef_exemption: nil}, _latest), do: false

  defp outside_ksef?(invoice, latest),
    do: invoice |> Obligation.of_correction(latest) |> Obligation.outside_ksef_allowed?()
end
