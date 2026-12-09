defmodule FirmowidWeb.Invoicing.Components.BankTransferModal do
  @moduledoc """
  The payment details of an invoice in Figma's "Duży Modal Container": who to pay,
  their NIP and address, the account and its SWIFT code, the transfer title, the
  KSeF number, the amount and its currency, each with a copy button; details the
  invoice lacks are left out. A cost invoice shows the seller's details to transfer to ("Transfer
  details"), a sales invoice the company's own details for the client ("Payment
  details"). A cost invoice read from a document rather than KSeF may be misread,
  so its details come with a reminder to check them against the invoice.
  """
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Button
  import FirmowidWeb.DesignSystem.Components.Alert
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.FigmaIcon

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.LocalDate
  alias FirmowidWeb.Invoicing.Components.InvoicePage

  attr :invoice, :map, required: true
  attr :amount, :any, default: nil, doc: "the amount due of a sales invoice's latest version"

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        sales?: is_struct(assigns.invoice, SalesInvoice),
        fields: fields(assigns.invoice, assigns.amount),
        read_from_document?: read_from_document?(assigns.invoice)
      )

    ~H"""
    <span>
      <.button
        id="show-transfer-details-button"
        phx-click={show_modal("bank-transfer-modal")}
        type="button"
        variant="outline"
        size="small"
      >
        {title(@sales?)}
      </.button>

      <.modal
        id="bank-transfer-modal"
        size="large"
        class="sm:max-w-[639px]"
        on_cancel={hide_modal("bank-transfer-modal")}
      >
        <:header>
          <div class="flex flex-col gap-2">
            <h3 id="bank-transfer-modal-title" class="text-xl/[1.3] font-medium text-black">
              {title(@sales?)}
            </h3>
            <p
              :if={due_date(@invoice)}
              id="bank-transfer-modal-description"
              class="text-base/[1.35] text-black"
            >
              {due_line(due_date(@invoice))}
            </p>
          </div>
        </:header>
        <div class="flex flex-col">
          <.alert
            :if={@read_from_document?}
            id="bank-transfer-verify-alert"
            tone="danger"
            class="mb-2"
          >
            {gettext("Always verify the copied details against the invoice!")}
          </.alert>
          <div
            :for={field <- @fields}
            class="flex items-center gap-4 border-b border-grey-200 py-2.5"
          >
            <label for={"transfer-#{field.id}"} class="w-26 shrink-0 text-sm text-grey-500">
              {field.label}
            </label>
            <p
              id={"transfer-#{field.id}"}
              class={[
                "min-w-0 flex-1 wrap-anywhere text-grey-900",
                field.id == "account" && "font-mono text-[13px]/normal",
                field.id == "amount" && "text-sm font-medium",
                field.id not in ["account", "amount"] && "text-sm"
              ]}
            >
              {field.shown}
            </p>
            <.button
              id={"copy-#{field.id}"}
              phx-hook="CopyToClipboard"
              data-copy-text={to_string(field.copy)}
              type="button"
              variant="ghost"
              size="small"
              class="px-1.75"
              aria-label={gettext("Copy %{field}", field: field.label)}
            >
              <.figma_icon name="copy" class="size-4" />
            </.button>
          </div>
          <p class="mt-4 text-sm text-grey-700">
            <%= if @sales? do %>
              {gettext(
                "After the payment you have nothing to do. When the money reaches the bank, Firmowid will match it to the invoice on its own."
              )}
            <% else %>
              {gettext(
                "After the transfer you have nothing to do. When the payment shows up in the bank, Firmowid will match it to the invoice on its own."
              )}
            <% end %>
          </p>
        </div>
      </.modal>
    </span>
    """
  end

  defp title(true), do: gettext("Payment details")
  defp title(false), do: gettext("Transfer details")

  defp due_date(%SalesInvoice{} = invoice), do: invoice.effective_due_date
  defp due_date(invoice), do: Map.get(invoice, :effective_due_date)

  defp due_line(date) do
    gettext("Payment due date %{date}, %{when}.",
      date: date,
      when: InvoicePage.days_note(date, LocalDate.today())
    )
  end

  # Sales invoices are issued in Firmowid; only cost invoices are read from documents.
  defp read_from_document?(%SalesInvoice{}), do: false
  defp read_from_document?(invoice), do: invoice.invoice_source == "document"

  defp fields(%SalesInvoice{} = invoice, amount) do
    present_fields([
      field("recipient", gettext("Recipient"), invoice.seller_display_name),
      field("nip", "NIP", invoice.seller_nip),
      field("address", gettext("Address"), invoice.seller_address),
      field("account", gettext("Account"), invoice.seller_account_number),
      field("swift", "SWIFT", invoice.seller_account_swift),
      field("title", gettext("Title"), invoice.invoice_number),
      field("ksef-number", gettext("KSeF number"), invoice.ksef_number)
      | amount_fields(amount || invoice.amount)
    ])
  end

  defp fields(invoice, _amount) do
    present_fields([
      field("recipient", gettext("Recipient"), invoice.effective_seller),
      field("nip", "NIP", invoice.effective_seller_nip),
      field("address", gettext("Address"), invoice.effective_seller_address),
      field("account", gettext("Account"), invoice.effective_account_number),
      field("swift", "SWIFT", invoice.effective_account_swift),
      field("title", gettext("Title"), invoice.invoice_identifier),
      field("ksef-number", gettext("KSeF number"), invoice.ksef_number)
      | amount_fields(invoice.effective_amount)
    ])
  end

  defp field(id, label, value), do: %{id: id, label: label, shown: value, copy: value}

  # Foreign sellers have no NIP, scans may lack an address or an account, and only
  # KSeF invoices have a KSeF number; a row with nothing to copy is left out.
  defp present_fields(fields), do: Enum.reject(fields, &(&1.copy in [nil, ""]))

  defp amount_fields(amount) do
    amount = Money.abs(amount)

    [
      %{id: "amount", label: gettext("Amount"), shown: amount, copy: Money.to_decimal(amount)},
      field("currency", gettext("Currency"), to_string(amount.currency))
    ]
  end
end
