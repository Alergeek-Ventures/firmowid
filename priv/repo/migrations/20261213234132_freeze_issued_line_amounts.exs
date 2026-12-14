defmodule Firmowid.Repo.Migrations.FreezeIssuedLineAmounts do
  @moduledoc """
  A line's net is now rounded to the grosz (`Firmowid.Invoicing.SalesInvoiceItem`), so an
  already issued invoice would otherwise show totals other than the ones it was issued with.
  Each line of such an invoice whose net has more than two decimals therefore states its old
  unrounded net, VAT and gross, which the calculations prefer. Lines whose net is in grosz
  compute the same amounts either way, drafts recompute them, and lines that already state
  amounts (imports from KSeF) are left alone. Advance invoices are skipped: stated amounts mark
  an advance as imported (`shows_order_value?` in `FirmowidUI.Invoicing.Components.SalesInvoice`),
  and no issued advance has such a line.
  """

  use Ecto.Migration

  def up do
    execute("""
    WITH frozen AS (
      SELECT i.id,
             i.quantity * i.unit_price - COALESCE(i.discount, 0) AS net,
             CASE i.vat_rate
               WHEN '23' THEN 0.23 WHEN '22' THEN 0.22 WHEN '8' THEN 0.08 WHEN '7' THEN 0.07
               WHEN '5' THEN 0.05 WHEN '4' THEN 0.04 WHEN '3' THEN 0.03 ELSE 0
             END AS rate
      FROM sales_invoice_items AS i
      JOIN sales_invoices AS s ON s.id = i.sales_invoice_id
      WHERE s.invoice_number IS NOT NULL
        AND s.ksef_invoice_kind IS DISTINCT FROM 'advance'
        AND i.stated_net_value IS NULL AND i.stated_vat_value IS NULL AND i.stated_gross_value IS NULL
        AND i.quantity * i.unit_price - COALESCE(i.discount, 0)
            <> ROUND(i.quantity * i.unit_price - COALESCE(i.discount, 0), 2)
    )
    UPDATE sales_invoice_items AS i
    SET stated_net_value = frozen.net,
        stated_vat_value = frozen.net * frozen.rate,
        stated_gross_value = frozen.net + frozen.net * frozen.rate
    FROM frozen
    WHERE i.id = frozen.id
    """)
  end

  def down, do: :ok
end
