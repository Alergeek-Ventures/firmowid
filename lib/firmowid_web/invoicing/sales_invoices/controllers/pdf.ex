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

  plug :put_view, html: FirmowidUI.Invoicing.Components.SalesInvoice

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

  def index(conn, %{"id" => id}) do
    opts = [scope: conn.assigns.ash_scope, load: @pdf_loads]

    case SalesInvoice.by_id(id, opts) do
      {:ok, sales_invoice} ->
        logo_url =
          Invoicing.get_logo_url(sales_invoice.organization_id, scope: conn.assigns.ash_scope)

        render_sales_invoice(conn, sales_invoice, logo_url)

      {:error, _} ->
        send_resp(conn, 404, "Not found")
    end
  end

  defp render_sales_invoice(conn, %SalesInvoice{} = sales_invoice, logo_url) do
    alias Firmowid.Invoicing.Calculations.AnnotatedCorrections

    sales_invoice =
      then(sales_invoice, fn inv -> %{inv | corrections: AnnotatedCorrections.annotate(inv)} end)

    sales_invoice =
      case sales_invoice.reference_invoice do
        %SalesInvoice{} = reference_invoice ->
          reference_invoice =
            Ash.load!(
              reference_invoice,
              [:net_value, :vat_value, :gross_value, :amount, sales_invoice_items: @item_calcs],
              scope: conn.assigns.ash_scope
            )

          %{sales_invoice | reference_invoice: reference_invoice}

        _ ->
          sales_invoice
      end

    render(conn, :sales_invoice,
      layout: false,
      sales_invoice: sales_invoice,
      currency_rate: Invoicing.get_currency_rate(sales_invoice),
      reference_invoice: sales_invoice.reference_invoice,
      class: "mx-auto",
      show_vat: conn.assigns.current_org.is_vat_payer,
      logo_url: logo_url,
      logo_data_uri: nil,
      footer_logo_data_uri: nil,
      include_internal_note_page: true,
      firmowid_branding: Invoicing.firmowid_branding?(conn.assigns.current_org)
    )
  end

  # sobelow_skip ["XSS.SendResp"]
  # The body is a generated PDF binary, served as an application/pdf attachment,
  # not user-provided HTML; invoice lookup remains scoped to the authenticated actor.
  def pdf(conn, %{"id" => id}) do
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
              filename: filename,
              content_type: "application/pdf"
            )

          {:error, _reason} ->
            send_resp(conn, 500, "PDF generation failed")
        end
    end
  end
end
