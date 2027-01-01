defmodule Firmowid.Invoicing.Services.SalesInvoiceBasePdf do
  @moduledoc """
  Generates the base PDF for sales invoices without any post-processing.
  """

  import Firmowid.Invoicing.SalesInvoice, only: [is_correction_kind: 1]

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.PdfUtils
  alias FirmowidUI.Invoicing.Components.SalesInvoice, as: InvoiceDocument
  alias FirmowidWeb.Infrastructure.Utilities.PdfHelpers

  @item_calcs [:net_value, :vat_value, :gross_value]
  @doc """
  Generates the base sales-invoice PDF. `:firmowid_branding` is required: whether the
  footer carries Firmowid's logo and link (`Firmowid.Invoicing.firmowid_branding?/1`).
  """
  @spec generate(SalesInvoice.t(), keyword()) :: {:ok, binary()} | {:error, term()}
  def generate(%SalesInvoice{} = invoice, opts) do
    alias Firmowid.Invoicing.Services.SalesInvoiceChain

    ash_opts = [scope: Keyword.fetch!(opts, :scope)]

    invoice
    |> Ash.load!(base_loads(invoice), ash_opts)
    |> maybe_load_reference_invoice(ash_opts)
    |> then(fn inv -> %{inv | corrections: SalesInvoiceChain.annotate(inv)} end)
    |> render(opts)
  end

  @doc """
  Renders the PDF of a document whose calculations and relationships are already loaded, such as
  the unsaved one of a pro forma. Takes the options of `generate/2` without the scope.
  """
  @spec render(SalesInvoice.t(), keyword()) :: {:ok, binary()} | {:error, term()}
  def render(%SalesInvoice{} = invoice, opts) do
    show_vat = Keyword.get(opts, :show_vat, true)
    firmowid_branding = Keyword.fetch!(opts, :firmowid_branding)

    logo_data_uri = opts |> Keyword.get(:logo_url) |> PdfHelpers.url_to_data_uri()
    footer_logo_data_uri = PdfHelpers.file_to_data_uri(footer_logo_path())

    html_content =
      PdfHelpers.render_pdf_html(
        InvoiceDocument,
        :sales_invoice,
        [
          layout: false,
          sales_invoice: invoice,
          reference_invoice: invoice.reference_invoice,
          show_vat: show_vat,
          logo_data_uri: logo_data_uri,
          footer_logo_data_uri: footer_logo_data_uri,
          class: "mx-auto",
          body_chrome: false,
          include_internal_note_page: false,
          firmowid_branding: firmowid_branding
        ],
        page_margins: %{top: 96, bottom: 204, left: 32, right: 32},
        first_page_margin_top: 64
      )

    PdfUtils.render_html_to_pdf(html_content,
      scale: 1.25,
      header_html:
        PdfHelpers.render_pdf_html(
          InvoiceDocument,
          :sales_invoice_print_header,
          [
            layout: false,
            sales_invoice: invoice,
            show_vat: show_vat,
            logo_data_uri: logo_data_uri
          ],
          page_margins: %{top: 64, bottom: 204, left: 32, right: 32}
        ),
      footer_html:
        PdfHelpers.render_pdf_html(
          InvoiceDocument,
          :sales_invoice_print_footer,
          [
            layout: false,
            sales_invoice: invoice,
            footer_logo_data_uri: footer_logo_data_uri,
            firmowid_branding: firmowid_branding
          ],
          page_margins: %{top: 64, bottom: 204, left: 32, right: 32}
        )
    )
  end

  defp maybe_load_reference_invoice(%{ksef_invoice_kind: kind} = invoice, _ash_opts) when not is_correction_kind(kind),
    do: invoice

  defp maybe_load_reference_invoice(
         %{reference_invoice: %SalesInvoice{}, corrected_invoice: %SalesInvoice{}} = invoice,
         ash_opts
       ) do
    reference_invoice =
      Ash.load!(
        invoice.reference_invoice,
        [
          :net_value,
          :vat_value,
          :gross_value,
          :amount,
          :currency,
          sales_invoice_items: @item_calcs
        ],
        ash_opts
      )

    %{invoice | reference_invoice: reference_invoice}
  end

  defp maybe_load_reference_invoice(invoice, ash_opts) do
    invoice = Ash.load!(invoice, [:reference_invoice, :corrected_invoice], ash_opts)

    reference_invoice =
      Ash.load!(
        invoice.reference_invoice,
        [
          :net_value,
          :vat_value,
          :gross_value,
          :amount,
          :currency,
          sales_invoice_items: @item_calcs
        ],
        ash_opts
      )

    %{invoice | reference_invoice: reference_invoice}
  end

  defp footer_logo_path do
    Path.join(:code.priv_dir(:firmowid), "static/images/invoice_firmowid_logo.png")
  end

  defp base_loads(invoice) do
    loads = [
      :net_value,
      :vat_value,
      :gross_value,
      :amount,
      :amount_due,
      :is_paid_on_issue,
      :is_paid_advance_correction,
      :payment_date,
      :given_correction_shares,
      :settlement_entries,
      :third_parties,
      sales_invoice_items: @item_calcs
    ]

    if loaded?(invoice.corrections) do
      loads
    else
      loads ++ [corrections: [:amount, :third_parties, sales_invoice_items: @item_calcs]]
    end
  end

  defp loaded?(%Ash.NotLoaded{}), do: false
  defp loaded?(_value), do: true
end
