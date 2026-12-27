defmodule FirmowidMcp.Invoicing do
  @moduledoc "Model guidance for invoice reading, optional drafts and user-confirmed issuance."

  @doc "Restricts invoice preparation and issuance to business buyers on the MCP interface."
  @spec action_context() :: %{shared: %{business_buyers_only?: true}}
  def action_context, do: %{shared: %{business_buyers_only?: true}}

  @doc "Returns the invoice workflow instructions advertised by the MCP server."
  @spec instructions() :: String.t()
  def instructions do
    """
    Before preparing, saving, revising, correcting or issuing an invoice or a pro forma, check whether the buyer
    is purchasing as a business. Business buyers include sole traders and companies with a tax ID.
    If the buyer is a private individual not purchasing as a business, do not call Firmowid tools for
    that request, including get_ksef_connection_status or invoice previews.
    Give a short explanation that this MCP workflow supports business buyers only and direct the user
    to issue the consumer invoice or pro forma in the Firmowid web app:
    #{FirmowidMcp.endpoint().url()}#{FirmowidWeb.Invoicing.Utilities.Navigation.sales_invoice_creator_path()}.
    Then stop. Do not present an invoice table or totals, collect more invoice data, ask for PESEL,
    invent a tax ID, relabel the buyer as a company, suggest retrying, or say the integration needs
    consumer support added. Connecting KSeF does not enable consumer invoice workflows through MCP.
    If the buyer's business/private status is unclear, clarify it before calling Firmowid tools.
    This restriction does not prevent reading existing consumer invoices and pro formas.

    For invoice reads and supported business-buyer workflows, call get_ksef_connection_status
    for the authenticated organization.
    If disconnected or expired, follow the KSeF connection instructions; when can_connect is false,
    say that an organization administrator must connect it.
    A missing KSeF connection prevents issuance, not read-only previews or saving complete drafts.
    Stored invoice data remains available without a KSeF connection: continue reading it if the user wants,
    and explain that it may be out of date. A connected status does not guarantee synchronization freshness;
    get_company_brief tells accountants and administrators when KSeF and the bank were last fetched.
    Use list_sales_invoices and list_cost_invoices to read invoice data with filters and pagination.
    Use get_sales_invoice to read an invoice's items, effective correction chain and KSeF submission status.
    Use get_cost_invoice to read what a cost invoice was for, its lines, VAT, seller's account and corrections.
    "[personal number hidden]" in a result stands for a number that looks like a private person's and is not sent
    here. The invoice itself is complete: do not guess the digits or call the data missing. The user sees the
    number in the Firmowid web app.

    For a supported business buyer, collect invoice data in the conversation, then call
    preview_sales_invoice to open the confirmation widget. The business-only restriction also applies
    to resuming saved drafts and preparing corrections.
    For corrections, first read the source invoice with get_sales_invoice, then call preview_sales_invoice_correction.
    The user must review the document, select its number and confirm issuance inside the widget.
    Never issue an invoice or correction just because the user approved it in chat. Opening a preview is read-only;
    only a widget click issues the document and starts submission. Issuance requires an active KSeF connection.
    Stop after a preview widget opens and let the user interact; do not repeat the invoice beneath it.
    The widget reports whether the document is sending, accepted by KSeF, returned to a draft or removed after a failed correction.
    A saved document or queued job is not KSeF acceptance. Never claim acceptance until a KSeF number is present.

    A saved draft is optional, not a required step. Prefer collecting data in chat and opening the preview directly.
    A draft is a complete invoice without a number, never partial data; incomplete details stay in the conversation.
    Use create_sales_invoice_draft only when the user explicitly wants to issue a complete invoice later, and
    update_sales_invoice_draft to revise such a draft; both are available without KSeF.
    To issue a draft, pass its invoice_id to preview_sales_invoice and follow the same confirmation widget.
    The draft keeps its ID when issued. If KSeF does not accept an issued invoice, it returns to a draft without a number;
    a rejected correction is removed.

    A pro forma asks the buyer to pay. It is not an invoice: it never goes to KSeF and counts towards neither
    sales nor taxes, so never present it as an invoice or add it to sales. Prepare one only when the user asks for
    a pro forma. Collect its data in the conversation and call preview_pro_forma, which needs no KSeF connection:
    skip get_ksef_connection_status. As with an invoice, only the user's click in the widget issues it; stop after
    the widget opens. Use list_pro_formas and get_pro_forma to read issued pro formas. When the user wants the VAT
    invoice of a pro forma, usually once it is paid, ask for the sale date and call
    create_invoice_draft_from_pro_forma, then offer to issue the saved draft with preview_sales_invoice. Pro formas
    are e-mailed, downloaded and deleted only in the Firmowid web app.

    An expected invoice is a sales invoice the company plans to issue on a later day. Read them with
    list_expected_invoices. It has no number, is not in KSeF and is not a sale, so never add it to sales. Expected
    invoices are added, changed and issued only in the Firmowid web app.
    """
  end
end
