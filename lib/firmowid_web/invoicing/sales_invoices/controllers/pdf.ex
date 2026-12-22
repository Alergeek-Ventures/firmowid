# credo:disable-for-this-file ExDNA.Credo
# Duplicate branch handling mirrors shared controller behavior but lives in a
# separate feature boundary; unifying it would require non-trivial
# cross-controller extraction beyond a small local refactor.
defmodule FirmowidWeb.Invoicing.SalesInvoices.Controllers.Pdf do
  @moduledoc false
  use FirmowidWeb, :controller

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.SalesInvoicePdf
  alias FirmowidWeb.Invoicing.Utilities.InvoiceDownloadParams

  @item_calcs [:net_value, :vat_value, :gross_value]
  @pdf_loads [
    :amount,
    :amount_due,
    :settlement_entries,
    :is_paid_on_issue,
    :payment_date,
    :internal_note,
    :corrected_invoice,
    :net_value,
    :vat_value,
    :gross_value,
    :third_parties,
    sales_invoice_items: @item_calcs,
    corrections: [:amount, :third_parties, sales_invoice_items: @item_calcs],
    reference_invoice: [],
    latest_correction: [:amount, :third_parties, sales_invoice_items: @item_calcs]
  ]

  def pdf(conn, params), do: send_pdf(conn, params, :attachment)

  def preview(conn, params), do: send_pdf(conn, params, :inline)

  # sobelow_skip ["XSS.SendResp"]
  # The body is a generated PDF binary, served as application/pdf, not user-provided
  # HTML; invoice lookup remains scoped to the authenticated actor.
  defp send_pdf(conn, %{"id" => id}, disposition) do
    include_internal_note = InvoiceDownloadParams.parse_include_internal_note(conn.params)
    opts = [scope: conn.assigns.ash_scope, load: @pdf_loads]

    case SalesInvoice.by_id(id, opts) do
      {:error, _} ->
        send_resp(conn, 404, "Not found")

      {:ok, sales_invoice} ->
        logo_url =
          Invoicing.get_logo_url(sales_invoice.organization_id, scope: conn.assigns.ash_scope)

        case SalesInvoicePdf.generate(sales_invoice,
               show_vat: conn.assigns.current_org.is_vat_payer,
               logo_url: logo_url,
               firmowid_branding: Invoicing.firmowid_branding?(conn.assigns.current_org),
               include_internal_note: include_internal_note,
               scope: conn.assigns.ash_scope
             ) do
          {:ok, pdf_binary} ->
            filename = (sales_invoice.invoice_number || "faktura") <> ".pdf"

            send_download(conn, {:binary, pdf_binary},
              disposition: disposition,
              filename: filename,
              content_type: "application/pdf"
            )

          {:error, _reason} ->
            send_resp(conn, 500, "PDF generation failed")
        end
    end
  end
end
