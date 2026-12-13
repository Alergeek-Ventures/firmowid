defmodule Firmowid.Repo.Migrations.ClearUnreadAwaitingHistoryReconciliation do
  @moduledoc """
  History reconciliation reads only VAT invoices and standalone corrections
  (`SalesInvoice.revenue_filter/0`), but an import marked every historical sales invoice as
  awaiting it. An advance invoice, a correction it settles with the invoice it corrects and an
  invoice of no kind would keep that flag forever, so it is cleared from them.
  """

  use Ecto.Migration

  def up do
    execute("""
    UPDATE sales_invoices AS invoice
    SET awaiting_history_reconciliation = false
    WHERE invoice.awaiting_history_reconciliation
      AND NOT (
        invoice.ksef_invoice_kind IS NOT DISTINCT FROM 'vat'
        OR (
          invoice.ksef_invoice_kind IS NOT DISTINCT FROM 'kor'
          AND invoice.corrected_invoice_id IS NULL
          AND NOT EXISTS (
            SELECT 1 FROM sales_invoice_correction_shares AS share
            WHERE share.correction_id = invoice.id
          )
        )
      )
    """)
  end

  def down, do: :ok
end
