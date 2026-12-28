defmodule FirmowidWeb.Invoicing.Transactions.Components.RefundComponents do
  @moduledoc """
  What the transaction page shows of an overpayment: on the incoming transfer what is left and the
  client's next invoices it may pay, on the outgoing one the overpaid transfer it gives back.
  """

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Finances.Transaction
  alias FirmowidWeb.Invoicing.Components.InvoicePage
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias Phoenix.LiveView.Rendered

  attr :transaction, Transaction, required: true

  attr :next_invoice, :any,
    required: true,
    doc: "the client's invoice the overpayment may pay next, if any"

  @doc "Renders what an overpaid transfer has left and what can be done with it."
  @spec overpayment(map()) :: Rendered.t()
  def overpayment(assigns) do
    ~H"""
    <div id="overpayment" class="flex flex-col gap-3 border-t border-grey-200 pt-4">
      <div class="flex items-baseline justify-between gap-4">
        <h3 class="text-base text-grey-900">{gettext("Overpayment")}</h3>
        <p class="text-base font-semibold whitespace-nowrap text-grey-900 tabular-nums">
          {@transaction.unassigned_amount}
        </p>
      </div>
      <InvoicePage.panel_text>
        {if is_nil(@next_invoice),
          do:
            gettext(
              "You can give it back with a transfer. Once it is in your bank account, Firmowid proposes linking it with this payment."
            ),
          else:
            gettext(
              "Use it for the client's next invoice, or give it back with a transfer. Firmowid then proposes linking it with this payment."
            )}
      </InvoicePage.panel_text>
      <InvoicePage.proposal_card
        :if={@next_invoice}
        id={"overpayment-invoice-#{@next_invoice.id}"}
        accent="teal"
        name={@next_invoice.invoice_number}
        meta={gettext("due %{date}", date: @next_invoice.effective_due_date)}
        amount={@next_invoice.outstanding_amount}
        stack
      >
        <:action>
          <.button
            type="button"
            phx-click="connect_invoice"
            phx-value-invoice_id={@next_invoice.id}
            variant="outline"
            accent="teal"
            size="small"
          >
            {pgettext("overpayment", "Use")}
          </.button>
        </:action>
      </InvoicePage.proposal_card>
    </div>
    """
  end

  attr :suggestions, :list, required: true
  slot :inner_block, doc: "what else the transfer may be, folded"

  @doc "Renders the overpaid transfers an outgoing one may give back, each with a confirmation."
  @spec proposals(map()) :: Rendered.t()
  def proposals(assigns) do
    ~H"""
    <InvoicePage.panel
      id="refund-suggestions"
      data-state="refund-open"
      align="start"
      title={gettext("Refund of an overpayment")}
      class="max-lg:order-1 max-md:px-4"
    >
      <InvoicePage.panel_text>
        {gettext("This recipient paid you too much. Does this transfer give it back?")}
      </InvoicePage.panel_text>
      <div class="flex flex-col gap-2">
        <InvoicePage.proposal_card
          :for={{suggestion, index} <- Enum.with_index(@suggestions)}
          id={"refund-suggestion-#{suggestion.transaction_id}"}
          accent="rust"
          name={suggestion.counterparty_name}
          meta={gettext("payment of %{date}", date: suggestion.booking_date)}
          amount={suggestion.overpayment}
          stack
        >
          <:action>
            <.button
              type="button"
              phx-click="connect_refund"
              phx-value-transaction_id={suggestion.transaction_id}
              variant={if index == 0, do: "primary", else: "outline"}
              accent="rust"
              size="small"
            >
              {gettext("Match")}
            </.button>
          </:action>
        </InvoicePage.proposal_card>
      </div>
      <InvoicePage.more_options :if={@inner_block != []} id="more-options">
        <div class="flex flex-col gap-4 pt-4">{render_slot(@inner_block)}</div>
      </InvoicePage.more_options>
    </InvoicePage.panel>
    """
  end

  attr :transaction, Transaction, required: true
  attr :return_to, :string, default: nil

  @doc "Renders the overpaid transfer that the outgoing one gave back."
  @spec matched(map()) :: Rendered.t()
  def matched(assigns) do
    ~H"""
    <InvoicePage.panel
      id="transaction-matching"
      data-state="refund"
      align="start"
      title={gettext("Refund of an overpayment")}
      class="max-lg:order-2 max-md:px-4"
    >
      <:action>
        <InvoicePage.complete_status
          undo
          phx-click="disconnect_refund"
          aria-label={gettext("Undo matching")}
          title={gettext("Undo matching")}
        />
      </:action>
      <InvoicePage.panel_text>
        {gettext("This transfer gave back what the client had overpaid.")}
      </InvoicePage.panel_text>
      <.transfer_row
        transaction={@transaction.refunded_transaction}
        title={@transaction.refunded_transaction.debtor_name || gettext("Incoming payment")}
        return_to={Navigation.transaction_show_path(@transaction, @return_to)}
      />
    </InvoicePage.panel>
    """
  end

  attr :transaction, Transaction, required: true, doc: "the other transfer of the pair"
  attr :title, :string, required: true
  attr :return_to, :string, required: true

  @doc "Renders the other transfer of a payment and its refund, as a row leading to it."
  @spec transfer_row(map()) :: Rendered.t()
  def transfer_row(assigns) do
    ~H"""
    <div
      id={"refund-transfer-#{@transaction.id}"}
      class="flex items-center justify-between gap-4 border-b border-grey-100 py-3 last:border-b-0"
    >
      <div class="flex min-w-0 flex-col gap-1">
        <.link
          kind="unstyled"
          navigate={Navigation.transaction_show_path(@transaction, @return_to)}
          class="truncate role-card-title hover:underline"
        >
          {@title}
        </.link>
        <p class="role-secondary">{@transaction.booking_date}</p>
      </div>
      <p class="role-amount whitespace-nowrap">{@transaction.amount}</p>
    </div>
    """
  end
end
