defmodule FirmowidWeb.Invoicing.ProFormas.Components.ProFormaReview do
  @moduledoc """
  The creator's last step for a pro forma: the document, its number, notes and the e-mail to the
  client. Unlike `FirmowidWeb.Invoicing.SalesInvoices.Components.InvoiceReview` it has neither KSeF
  nor drafts.
  """
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button

  attr :invoice, :map, required: true, doc: "the wizard's state"
  attr :preview_invoice, :map, required: true
  attr :invoice_number, :string, required: true
  attr :invoice_warnings, :list, required: true

  attr :series_suggestions, :map,
    required: true,
    doc: "the next number of each sequence, offered as buttons"

  attr :organization, :map, required: true
  attr :logo_url, :any, required: true
  attr :counterparty_check, :map, required: true
  attr :should_send_emails, :boolean, required: true

  @doc "Renders the review a pro forma is issued from."
  @spec pro_forma_review(map()) :: Phoenix.LiveView.Rendered.t()
  def pro_forma_review(assigns) do
    ~H"""
    <div id="pro-forma-review" class="mbs-8 flex gap-6">
      <div class="max-w-[650px] flex-1">
        <div class="overflow-clip rounded-lg border border-grey-200 bg-white shadow-sm">
          <FirmowidUI.Invoicing.Components.SalesInvoice.sales_invoice
            sales_invoice={@preview_invoice}
            show_vat={@organization.is_vat_payer}
            logo_url={@logo_url}
            firmowid_branding={Firmowid.Invoicing.firmowid_branding?(@organization)}
          />
        </div>
      </div>

      <div class="w-74 shrink-0 space-y-6">
        <h2 class="mbe-4 text-lg font-medium text-grey-700">{gettext("Pro forma details")}</h2>
        <FirmowidUI.Invoicing.Components.InvoiceNumber.invoice_number
          label={gettext("Pro forma number")}
          invoice_number={@invoice_number}
          warnings={@invoice_warnings}
          next_numbers_by_series={@series_suggestions}
          submit_event="issue_pro_forma"
        />

        <FirmowidUI.Invoicing.Components.InvoiceNotes.invoice_notes
          invoice_note={@invoice.invoice_note}
          internal_note={@invoice.internal_note}
          pro_forma?
        />

        <form id="pro-forma-email-form" phx-change="toggle_should_send_emails">
          <label class="flex items-center gap-3 text-sm font-medium text-grey-700">
            <input
              type="checkbox"
              name="should_send_emails"
              value="true"
              checked={@should_send_emails}
              disabled={!@counterparty_check.valid}
              aria-describedby={if not @counterparty_check.valid, do: "pro-forma-email-hint"}
              class="size-4 rounded border-grey-300 text-teal-600 focus:ring-teal-500 disabled:cursor-not-allowed disabled:opacity-60"
            />
            <span>{gettext("Email the pro forma to the client")}</span>
          </label>
          <p
            :if={!@counterparty_check.valid}
            id="pro-forma-email-hint"
            class="mbs-1 ps-7 text-sm/snug text-grey-600"
          >
            {gettext(
              "We do not have the client's email address. You can download the PDF and send it yourself."
            )}
          </p>
        </form>

        <.button
          id="issue-pro-forma-button"
          type="button"
          phx-click="issue_pro_forma"
          phx-disable-with={gettext("Processing...")}
          class="h-11 w-full"
          disabled={String.trim(@invoice_number) == ""}
          variant="primary"
          accent="teal"
        >
          {gettext("Issue pro forma")}
        </.button>
      </div>
    </div>
    """
  end
end
