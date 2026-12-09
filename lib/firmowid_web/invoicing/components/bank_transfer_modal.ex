defmodule FirmowidWeb.Invoicing.Components.BankTransferModal do
  @moduledoc """
  The payment details of an invoice in Figma's "Duży Modal Container": who to pay,
  the account, the transfer title and the amount, each with a copy button. A cost
  invoice shows the seller's details to transfer to ("Transfer details"), a sales
  invoice the company's own details for the client ("Payment details").
  """
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Button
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
        fields: fields(assigns.invoice, assigns.amount)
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
          <div
            :for={field <- @fields}
            class="flex items-center gap-4 border-b border-grey-200 py-2.5"
          >
            <label for={"transfer-#{field.id}"} class="w-26 shrink-0 text-sm text-grey-500">
              {field.label}
            </label>
            <div class="flex min-w-0 flex-1 flex-col gap-0.5">
              <p
                id={"transfer-#{field.id}"}
                class={[
                  "wrap-anywhere text-grey-900",
                  field.id == "account" && "font-mono text-[13px]/normal",
                  field.id == "amount" && "text-sm font-medium",
                  field.id not in ["account", "amount"] && "text-sm"
                ]}
              >
                {field.shown}
              </p>
              <p :if={field[:note]} class="text-xs/[1.4] font-medium text-grey-500">{field.note}</p>
            </div>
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

  defp fields(%SalesInvoice{} = invoice, amount) do
    [
      %{
        id: "recipient",
        label: gettext("Recipient"),
        shown: invoice.seller_display_name,
        copy: invoice.seller_display_name,
        note: invoice.seller_address
      },
      %{
        id: "account",
        label: gettext("Account"),
        shown: invoice.seller_account_number,
        copy: invoice.seller_account_number
      },
      %{
        id: "title",
        label: gettext("Title"),
        shown: invoice.invoice_number,
        copy: invoice.invoice_number
      },
      amount_field(amount || invoice.amount)
    ]
  end

  defp fields(invoice, _amount) do
    [
      %{
        id: "recipient",
        label: gettext("Recipient"),
        shown: invoice.seller,
        copy: invoice.seller,
        note: invoice.effective_seller_address
      },
      %{
        id: "account",
        label: gettext("Account"),
        shown: invoice.effective_account_number,
        copy: invoice.effective_account_number
      },
      %{
        id: "title",
        label: gettext("Title"),
        shown: invoice.invoice_identifier,
        copy: invoice.invoice_identifier
      },
      amount_field(invoice.effective_amount)
    ]
  end

  defp amount_field(amount) do
    amount = Money.abs(amount)
    %{id: "amount", label: gettext("Amount"), shown: amount, copy: Money.to_decimal(amount)}
  end
end
