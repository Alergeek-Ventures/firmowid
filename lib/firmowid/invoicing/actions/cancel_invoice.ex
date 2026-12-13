defmodule Firmowid.Invoicing.Actions.CancelInvoice do
  @moduledoc """
  Cancels a KSeF-submitted VAT invoice by issuing a correction in the FK series
  that keeps the latest effective items with zero quantities.
  """

  use Ash.Resource.Actions.Implementation

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CorrectionReason
  alias Firmowid.LocalDate

  # Only what the cancelling correction states itself: the items it zeroes and the dates and
  # kind it keeps. Everything else comes from the corrected invoice through
  # `Changes.PrepareCorrection`, which owns the fields a correction copies.
  @cancelled_snapshot_load [:sales_invoice_items, :sale_date, :due_date, :invoice_type]

  @impl true
  def run(input, _opts, context) do
    opts = Ash.Context.to_opts(context)

    invoice =
      SalesInvoice
      |> Ash.get!(input.arguments.invoice_id, opts)
      |> Ash.load!([:effective_snapshot, :is_cancellable], opts)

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
          confirm_corrected_buyer_vat_id: input.arguments.confirm_corrected_buyer_vat_id
        },
        Keyword.put(opts, :action, :correct)
      )
    else
      {:error, "can only cancel a VAT invoice KSeF accepted that is not cancelled yet"}
    end
  end
end
