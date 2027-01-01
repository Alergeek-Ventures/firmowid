defmodule FirmowidWeb.Invoicing.Components.CostInvoiceDetails do
  @moduledoc false
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.FigmaIcon
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.Menu
  import FirmowidWeb.Infrastructure.Hooks.RequireOrganization, only: [attach_access_hook: 2]
  import FirmowidWeb.Invoicing.Components.SellerAccountWarning
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Analysis
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.Refund
  alias Firmowid.Ksef
  alias Firmowid.LocalDate
  alias FirmowidWeb.Assistant.Utilities.Navigation, as: AssistantNavigation
  alias FirmowidWeb.Invoicing.Components.BankTransferModal
  alias FirmowidWeb.Invoicing.Components.InvoiceDetails
  alias FirmowidWeb.Invoicing.Components.InvoiceDownloadModal
  alias FirmowidWeb.Invoicing.Components.InvoicePage
  alias FirmowidWeb.Invoicing.Components.InvoiceTimeline
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias Phoenix.LiveView.JS

  @impl true
  def mount(socket) do
    {:ok, assign(attach_access_hook(socket, :scope), show_timeline: false)}
  end

  @impl true
  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign(
        :can_write_invoicing?,
        Ash.can?({CostInvoice, :toggle_skip}, assigns.current_user)
      )
      |> assign(:can_delete_invoice?, Ash.can?({CostInvoice, :destroy}, assigns.current_user))
      |> assign_category()

    socket =
      if Map.has_key?(assigns, :invoice) do
        documents = Enum.reverse([assigns.invoice | assigns.invoice.correction_invoices])

        socket
        |> assign(:invoices_for_preview, documents)
        |> assign_new(:shown_documents, fn -> assigns[:open_document] end)
        |> update(:shown_documents, &InvoiceDetails.keep_shown_documents(&1, documents))
      else
        socket
      end

    {:ok, socket}
  end

  attr :invoice, CostInvoice, required: true
  attr :potential_transactions, :list, default: []

  attr :account_change, :any,
    default: nil,
    doc: "The `SellerAccount.change/0` of this invoice; shown while the invoice waits for a transfer."

  attr :bank_connected?, :boolean,
    required: true,
    doc: "without a bank the invoice is marked as paid instead of skipped"

  attr :current_user, :map, required: true
  attr :return_to, :string, default: nil
  attr :scope, :map, required: true

  @impl true
  def render(assigns) do
    [delete_before, delete_after] =
      "Are you sure you want to delete invoice %{number}?"
      |> gettext(number: "__NUMBER__")
      |> String.split("__NUMBER__", parts: 2)

    # Under names of their own: LiveView would not send a change to a value the socket holds already.
    assigns =
      assign(assigns,
        delete_before: delete_before,
        delete_after: delete_after,
        announced_change: if(to_transfer?(assigns.invoice), do: assigns.account_change),
        copied_change: if(open?(assigns.invoice), do: assigns.account_change)
      )

    ~H"""
    <div id="invoice-show" class="flex flex-col">
      <InvoicePage.band
        accent="rust"
        number={@invoice.invoice_identifier}
        title={@invoice.effective_seller_display_name}
        return_to={@return_to}
        summary_key={settlement_key(@invoice)}
      >
        <:actions>
          <InvoicePage.ksef_history_button
            :if={@invoice.ksef_number != nil}
            phx-click="show_timeline"
            phx-target={@myself}
          />
          <.live_component
            :if={downloadable_as_pdf?(@invoice)}
            module={InvoiceDownloadModal}
            id={"cost-download-#{@invoice.id}"}
            download_path={
              if(several_documents?(@invoice),
                do: Navigation.cost_invoice_archive_path(@invoice),
                else: Navigation.cost_invoice_pdf_path(@invoice)
              )
            }
            trigger_variant="ghost"
            trigger_size="big"
            trigger_label={
              if(several_documents?(@invoice), do: gettext("Download ZIP"), else: gettext("Download"))
            }
            archive?={several_documents?(@invoice)}
            ksef_documents={InvoiceDownloadModal.ksef_documents(documents(@invoice, @scope))}
            button_label={
              if(several_documents?(@invoice),
                do: gettext("Download invoices"),
                else: gettext("Download PDF for printing")
              )
            }
          />
          <.link
            :if={!downloadable_as_pdf?(@invoice) and @invoice.blob != nil}
            kind="button"
            variant="ghost"
            size="big"
            external={@invoice.blob.url}
            download
          >
            <.figma_icon name="download" class="size-5" />{gettext("Download")}
          </.link>
          <%!-- Figma "Menu / Faktura sprzedażowa", the same dropdown on the cost side. --%>
          <.menu
            :if={ksef_link?(@invoice) or (@can_delete_invoice? and @invoice.is_deletable)}
            id="invoice-actions"
            label={gettext("More actions")}
            panel_class="w-70"
            trigger_class="size-9 text-grey-900 [&>svg]:size-5"
          >
            <.menu_item
              :if={ksef_link?(@invoice)}
              href={Ksef.invoice_url!(@invoice, scope: @scope)}
            >
              <span>{gettext("Show in")} <InvoicePage.ksef_wordmark /></span>
            </.menu_item>
            <.menu_separator :if={
              ksef_link?(@invoice) and @can_delete_invoice? and @invoice.is_deletable
            } />
            <.menu_item
              :if={@can_delete_invoice? and @invoice.is_deletable}
              tone="danger"
              description={gettext("The invoice disappears for good, this cannot be undone.")}
              phx-click={show_modal("delete-invoice-modal")}
            >
              {gettext("Delete")}
            </.menu_item>
          </.menu>
        </:actions>
        <:summary>
          <%!-- TODO(design-review): the amount owed back is rust (the invoice's side);
          alternative: teal, as incoming money --%>
          <InvoicePage.summary_item label={amount_label(@invoice, @bank_connected?)} first>
            <InvoicePage.summary_amount accent="rust" amount={total(@invoice)} />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item label={
            if(refund?(@invoice), do: gettext("Refund due date"), else: gettext("Payment due date"))
          }>
            <InvoicePage.summary_value
              id="due-date"
              value={@invoice.effective_due_date || "—"}
              note={
                if(open?(@invoice),
                  do: InvoicePage.days_note(@invoice.effective_due_date, LocalDate.today())
                )
              }
            />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item :if={@category} label={gettext("Category")}>
            <InvoicePage.category_value resolution={@category} />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item label={gettext("Project")}>
            <.live_component
              module={FirmowidWeb.Analysis.Components.EntryCategories}
              id="invoice-categories"
              entry={@invoice}
              scope={@scope}
            />
          </InvoicePage.summary_item>
          <InvoicePage.summary_item label={gettext("Status")}>
            <div class="flex flex-wrap gap-2">
              <.status_badge invoice={@invoice} bank_connected?={@bank_connected?} />
              <InvoicePage.status_badge
                :if={@announced_change}
                id="invoice-account-badge"
                tone="danger"
              >
                {badge_label()}
              </InvoicePage.status_badge>
            </div>
          </InvoicePage.summary_item>
        </:summary>
      </InvoicePage.band>

      <.modal
        :if={@can_delete_invoice? and @invoice.is_deletable}
        id="delete-invoice-modal"
        on_cancel={hide_modal("delete-invoice-modal")}
      >
        <p>
          {@delete_before}<span class="font-semibold">{@invoice.invoice_identifier}</span>{@delete_after}
        </p>
        <div class="mt-6 flex justify-end gap-3">
          <.button type="button" variant="tertiary" phx-click={hide_modal("delete-invoice-modal")}>
            {gettext("Cancel")}
          </.button>
          <.button
            phx-click={JS.exec("data-cancel", to: "#delete-invoice-modal") |> JS.push("delete")}
            variant="destructive"
            phx-disable-with={gettext("Deleting...")}
          >
            {gettext("Delete")}
          </.button>
        </div>
      </.modal>

      <InvoicePage.columns phone_flow={settlement_key(@invoice) == "partly_paid"}>
        <:left>
          <section
            :if={@show_timeline}
            class="rounded-sm bg-white p-6"
            phx-mounted={InvoicePage.reveal()}
          >
            <InvoiceTimeline.invoice_timeline invoice={@invoice} invoice_type={:cost} />
          </section>

          <InvoicePage.panel
            :if={!@show_timeline}
            id="invoice-details"
            data-motion-follow
            title={panel_title(@invoice, @shown_documents)}
            motion_key={if(@shown_documents, do: "document", else: "details")}
          >
            <:action>
              <.button
                type="button"
                variant="link"
                accent="rust"
                size="small"
                phx-click="toggle_document"
                phx-target={@myself}
              >
                <.figma_icon name="invoice_full" class="size-4" />
                {if @shown_documents, do: gettext("Show details"), else: gettext("Show invoice")}
              </.button>
            </:action>
            <%= if @shown_documents do %>
              <InvoiceDetails.invoice_preview>
                <:subpreview
                  :for={
                    invoice <- InvoiceDetails.shown_documents(@invoices_for_preview, @shown_documents)
                  }
                  invoice_number_label={invoice.invoice_identifier}
                >
                  <.preview invoice={invoice} />
                </:subpreview>
              </InvoiceDetails.invoice_preview>
            <% else %>
              <div class="flex flex-col">
                <InvoicePage.detail_row
                  label={gettext("Seller")}
                  value={@invoice.effective_seller_display_name}
                  note={
                    @invoice.effective_seller_nip &&
                      gettext("NIP %{nip}", nip: @invoice.effective_seller_nip)
                  }
                  piece_id="seller"
                />
                <InvoicePage.detail_row
                  label={gettext("Invoice number")}
                  value={@invoice.invoice_identifier}
                  piece_id="invoice-identifier"
                />
                <InvoicePage.detail_row
                  :if={@invoice.ksef_number != nil}
                  label={gettext("KSeF number")}
                  value={@invoice.ksef_number}
                  note={
                    @invoice.ksef_permanent_storage_date &&
                      gettext("assigned %{date}",
                        date: NaiveDateTime.to_date(@invoice.ksef_permanent_storage_date)
                      )
                  }
                  piece_id="ksef-id"
                />
                <InvoicePage.detail_row
                  :if={@invoice.original_invoice_ksef_number != nil}
                  label={gettext("KSeF ID of the corrected invoice")}
                  value={@invoice.original_invoice_ksef_number}
                  piece_id="original-invoice-ksef-id"
                />
                <InvoicePage.detail_row
                  label={gettext("Issue date")}
                  value={@invoice.issue_date}
                  piece_id="issue-date"
                />
                <InvoicePage.detail_row
                  :if={net_amount(@invoice)}
                  label={gettext("Net")}
                  value={net_amount(@invoice)}
                  piece_id="net-value"
                />
                <InvoicePage.detail_row
                  :if={@invoice.vat_amount != nil}
                  label={gettext("VAT")}
                  value={Money.new(:PLN, @invoice.vat_amount)}
                  note={InvoicePage.vat_rate_note(net_amount(@invoice), @invoice.vat_amount)}
                  piece_id="vat-amount"
                />
                <InvoicePage.detail_row
                  :if={@invoice.effective_payment_method != nil}
                  label={gettext("Payment method")}
                  value={InvoicePage.payment_method_label(@invoice.effective_payment_method)}
                  note={
                    InvoicePage.payment_term_note(@invoice.issue_date, @invoice.effective_due_date)
                  }
                  piece_id="payment-method"
                />
                <InvoicePage.detail_row
                  :if={item_names(@invoice) != []}
                  label={gettext("Items")}
                  value={hd(item_names(@invoice))}
                  note={
                    ngettext(
                      "%{count} line item",
                      "%{count} line items",
                      length(item_names(@invoice))
                    )
                  }
                  piece_id="items"
                />
              </div>
            <% end %>
          </InvoicePage.panel>
        </:left>
        <:right>
          <.payment_panel
            settlement={settlement_key(@invoice)}
            invoice={@invoice}
            potential_transactions={@potential_transactions}
            announced_change={@announced_change}
            copied_change={@copied_change}
            can_write={@can_write_invoicing?}
            bank_connected?={@bank_connected?}
            assistant?={AssistantNavigation.available?(@current_user.member.organization)}
            return_to={@return_to}
          />

          <InvoicePage.panel
            id="invoice-description"
            title={gettext("Internal description")}
          >
            <:action>
              <.button
                :if={@can_write_invoicing? and own_description?(@invoice)}
                type="button"
                variant="link"
                accent="rust"
                size="small"
                phx-click="restore_description"
                phx-target={@myself}
              >
                <.figma_icon name="return" class="size-4" />
                {gettext("Restore Firmowid description")}
              </.button>
            </:action>
            <InvoiceDetails.internal_note_form
              internal_note={description_text(@invoice)}
              can_write={@can_write_invoicing?}
              target={@myself}
              accent="rust"
            />
          </InvoicePage.panel>
        </:right>
      </InvoicePage.columns>
    </div>
    """
  end

  # An invoice with corrections, or a correction with its original, downloads as one ZIP
  # of every document in the chain; a lone invoice as its PDF.
  defp several_documents?(invoice), do: invoice.correction_invoices != [] or invoice.original_invoice_ksef_number != nil

  # The link carries the hash of the invoice's file, which may be still to fetch.
  defp ksef_link?(invoice), do: invoice.ksef_number != nil and invoice.blob != nil

  # The page loads only the direct corrections; one of them can have its own.
  defp documents(%{correction_invoices: []} = invoice, _scope), do: [invoice]

  defp documents(invoice, scope) do
    case CostInvoice.pdf_family(invoice, scope: scope) do
      {:ok, family} -> family
      {:error, _incomplete} -> [invoice | invoice.correction_invoices]
    end
  end

  # Which payment panel shows: the summary above changes along with it.
  defp settlement_key(%{skip_invoicing: true}), do: "skipped"

  defp settlement_key(invoice) do
    cond do
      InvoicePage.partly_paid?(invoice) -> "partly_paid"
      invoice.transactions == [] or Refund.missing_payment(invoice) != nil -> "open"
      true -> "matched"
    end
  end

  attr :settlement, :string, required: true, doc: "`settlement_key/1` of the invoice"
  attr :invoice, CostInvoice, required: true
  attr :potential_transactions, :list, required: true
  attr :announced_change, :any, required: true

  attr :copied_change, :any,
    required: true,
    doc: "also set for an invoice paid by card or in cash, whose account can still be copied"

  attr :can_write, :boolean, required: true
  attr :bank_connected?, :boolean, required: true
  attr :assistant?, :boolean, required: true
  attr :return_to, :string, default: nil

  defp payment_panel(%{settlement: "skipped"} = assigns) do
    ~H"""
    <InvoicePage.panel
      id="invoice-payment"
      align="start"
      data-state="skipped"
      title={InvoicePage.skipped_title(@bank_connected?, refund?(@invoice))}
    >
      <:action>
        <InvoicePage.skipped_status
          can_write={@can_write}
          bank_connected?={@bank_connected?}
          refund?={refund?(@invoice)}
          overdue?={past_due?(@invoice)}
        />
      </:action>
      <InvoicePage.panel_text>
        {InvoicePage.skipped_text(@bank_connected?, refund?(@invoice))}
      </InvoicePage.panel_text>
    </InvoicePage.panel>
    """
  end

  defp payment_panel(%{settlement: "partly_paid"} = assigns) do
    %{invoice: invoice, potential_transactions: candidates} = assigns
    linked = MapSet.new(invoice.transactions, & &1.id)

    assigns =
      assign(
        assigns,
        :others,
        Enum.reject(candidates, fn {transaction, _score} -> transaction.id in linked end)
      )

    ~H"""
    <InvoicePage.panel
      id="invoice-payment"
      align="start"
      data-state="partly_paid"
      title={gettext("Payment")}
      class="max-lg:order-first"
    >
      <:action>
        <.transfer_details invoice={@invoice} account_change={@copied_change} />
      </:action>
      <.seller_account_warning
        :if={@announced_change}
        id="new-seller-account"
        change={@announced_change}
        read_from_document?={@invoice.invoice_source == "document"}
      />
      <InvoicePage.paid_share
        id="invoice-paid-share"
        name={gettext("Amount paid")}
        paid={InvoicePage.paid_amount(@invoice)}
        total={InvoicePage.whole_amount(@invoice)}
        note={
          @invoice.effective_due_date && gettext("due %{date}", date: @invoice.effective_due_date)
        }
        remark={gettext("%{amount} left", amount: @invoice.outstanding_amount)}
        accent="rust"
        flat
      />
      <.paid_before_issue_note invoice={@invoice} />
      <InvoicePage.payments
        :if={@invoice.transactions != []}
        invoice={@invoice}
        return_to={Navigation.cost_invoice_show_path(@invoice, @return_to)}
      >
        <:action :let={transaction} :if={@can_write}>
          <.disconnect_button transaction_id={transaction.id} />
        </:action>
      </InvoicePage.payments>
      <InvoicePage.panel_text :if={@others != []}>
        {gettext("These transfers may be the rest. Choose the right one and Firmowid will add it.")}
      </InvoicePage.panel_text>
      <InvoicePage.proposals
        :if={@others != []}
        invoice={@invoice}
        accent="rust"
        potential_transactions={@others}
        name_field={:creditor_name}
      />
      <InvoicePage.more_options :if={@assistant? or @can_write} id="more-options">
        <InvoicePage.other_options
          folded
          invoice={@invoice}
          is_cost_invoice
          overdue?={past_due?(@invoice)}
          bank_connected?={@bank_connected?}
          assistant?={@assistant?}
          question={
            gettext(
              "Find the transfer that paid the rest of this invoice, also among transactions the proposals do not show."
            )
          }
          can_write={@can_write}
        />
      </InvoicePage.more_options>
    </InvoicePage.panel>
    """
  end

  defp payment_panel(%{invoice: %{transactions: [_ | _]}} = assigns) do
    assigns = assign(assigns, :payment_missing?, Refund.missing_payment(assigns.invoice) != nil)

    ~H"""
    <InvoicePage.panel
      id="invoice-payment"
      align="start"
      data-state={settlement_key(@invoice)}
      title={if(@payment_missing?, do: gettext("Match payment"), else: gettext("Matched payment"))}
    >
      <InvoicePage.panel_text>
        <%= cond do %>
          <% @payment_missing? -> %>
            {gettext(
              "Only the seller's refund is matched with this invoice. Its payment is still missing."
            )}
          <% @bank_connected? and Refund.expected?(@invoice, LocalDate.today()) -> %>
            {gettext(
              "After corrections, the seller still owes you %{amount}. When the refund comes in, you can match it on the page of that transfer.",
              amount: Refund.owed(@invoice)
            )}
          <% Refund.owed(@invoice) -> %>
            {gettext("After corrections, the seller still owes you %{amount}.",
              amount: Refund.owed(@invoice)
            )}
          <% Enum.any?(@invoice.transactions, &incoming?/1) -> %>
            {ngettext(
              "This invoice is settled. The incoming transfer below is the seller's refund.",
              "This invoice is settled. The incoming transfers below are the seller's refund.",
              Enum.count(@invoice.transactions, &incoming?/1)
            )}
          <% match?([_], @invoice.transactions) -> %>
            {gettext("This invoice is settled. Below is the transfer that paid it.")}
          <% true -> %>
            {gettext("This invoice is settled. Below are the transfers that paid it.")}
        <% end %>
      </InvoicePage.panel_text>
      <div class="flex flex-col gap-2">
        <InvoicePage.transfer_card
          :for={transaction <- @invoice.transactions}
          id={"matched-transaction-#{transaction.id}"}
          accent="rust"
          transaction={transaction}
          part={signed_part(@invoice, transaction)}
          name={
            if(incoming?(transaction), do: transaction.debtor_name, else: transaction.creditor_name)
          }
          score={InvoicePage.score_of(@potential_transactions, transaction)}
        >
          <:action>
            <.disconnect_button transaction_id={transaction.id} />
          </:action>
        </InvoicePage.transfer_card>
      </div>
      <%= if @payment_missing? and @potential_transactions != [] do %>
        <InvoicePage.panel_text>
          {gettext(
            "These bank transfers may be the payment for this invoice. Choose the right one and Firmowid will mark the invoice as paid."
          )}
        </InvoicePage.panel_text>
        <InvoicePage.proposals
          invoice={%{@invoice | effective_amount: total(@invoice)}}
          accent="rust"
          potential_transactions={@potential_transactions}
          name_field={:creditor_name}
        />
      <% end %>
    </InvoicePage.panel>
    """
  end

  defp payment_panel(assigns) do
    ~H"""
    <InvoicePage.panel
      id="invoice-payment"
      align="start"
      data-state="open"
      title={open_panel_title(@invoice, @bank_connected?)}
    >
      <:action>
        <.transfer_details invoice={@invoice} account_change={@copied_change} />
      </:action>
      <.seller_account_warning
        :if={@announced_change}
        id="new-seller-account"
        change={@announced_change}
        read_from_document?={@invoice.invoice_source == "document"}
      />
      <.paid_before_issue_note invoice={@invoice} />
      <InvoicePage.panel_text>
        <%= cond do %>
          <% not @bank_connected? and @potential_transactions == [] -> %>
            {InvoicePage.no_bank_text()}
          <% refund?(@invoice) and @potential_transactions != [] -> %>
            {ngettext(
              "This incoming transfer may be the refund of %{amount}. Match it and Firmowid will settle the invoice with it.",
              "One of these incoming transfers may be the refund of %{amount}. Choose the right one and Firmowid will settle the invoice with it.",
              length(@potential_transactions),
              amount: @invoice.effective_amount
            )}
          <% overpaid?(@invoice) and @invoice.correction_invoices == [] -> %>
            {gettext(
              "According to this invoice, the seller owes you %{amount}.",
              amount: @invoice.effective_amount
            )}
          <% Refund.expected?(@invoice, LocalDate.today()) -> %>
            {expected_refund_text(@invoice)}
          <% overpaid?(@invoice) or corrected_and_owed?(@invoice) -> %>
            {gettext("After corrections, the seller still owes you %{amount}.",
              amount: @invoice.effective_amount
            )}
          <% @potential_transactions == [] -> %>
            {gettext(
              "We found no transfers matching this invoice. You can search older transactions or skip searching."
            )}
          <% true -> %>
            {gettext(
              "These bank transfers may be the payment for this invoice. Choose the right one and Firmowid will mark the invoice as paid."
            )}
        <% end %>
      </InvoicePage.panel_text>
      <InvoicePage.proposals
        :if={@potential_transactions != []}
        invoice={@invoice}
        accent="rust"
        potential_transactions={@potential_transactions}
        name_field={if(refund?(@invoice), do: :debtor_name, else: :creditor_name)}
      />
      <%!-- Without a bank the options only mark the invoice as paid. --%>
      <InvoicePage.other_options
        :if={@bank_connected? or not InvoicePage.paid_before_issue?(@invoice)}
        invoice={@invoice}
        is_cost_invoice
        refund?={refund?(@invoice)}
        listed?={@potential_transactions != []}
        overdue?={past_due?(@invoice)}
        bank_connected?={@bank_connected?}
        assistant?={@assistant? and not overpaid?(@invoice)}
        question={payment_question(@invoice)}
        can_write={@can_write}
      />
    </InvoicePage.panel>
    """
  end

  defp corrected_and_owed?(invoice), do: invoice.correction_invoices != [] and Refund.owed(invoice) != nil

  # The corrections may make up most of the amount, so it is not the invoice's own.
  defp expected_refund_text(%{correction_invoices: []} = invoice) do
    gettext(
      "The seller owes you %{amount} back. Firmowid looks for the refund among the incoming transfers.",
      amount: invoice.effective_amount
    )
  end

  defp expected_refund_text(invoice) do
    gettext(
      "After corrections, the seller owes you %{amount}. Firmowid looks for the refund among the incoming transfers.",
      amount: invoice.effective_amount
    )
  end

  defp payment_question(invoice) do
    if refund?(invoice),
      do: gettext("Find the incoming transfer that refunds this invoice."),
      else: gettext("Find the transfer that paid this invoice, also among transactions the proposals do not show.")
  end

  defp open_panel_title(invoice, bank_connected?) do
    cond do
      refund?(invoice) -> gettext("Expected refund")
      bank_connected? -> gettext("Match payment")
      true -> gettext("Payment")
    end
  end

  # With the minus of an outgoing transfer, as its card shows the amount.
  defp signed_part(invoice, transaction) do
    with %Money{} = part <- InvoicePage.link_part(invoice, transaction), do: Money.negate!(part)
  end

  attr :invoice, CostInvoice, required: true

  # Says why less is to be paid than the invoice is for, or nothing.
  defp paid_before_issue_note(assigns) do
    ~H"""
    <InvoicePage.panel_text :if={
      Money.negative?(@invoice.effective_amount) and
        Decimal.positive?(@invoice.effective_paid_before_issue)
    }>
      {gettext("According to the invoice, %{amount} was paid before it was issued.",
        amount: Money.new!(@invoice.effective_amount.currency, @invoice.effective_paid_before_issue)
      )}
    </InvoicePage.panel_text>
    """
  end

  attr :transaction_id, :string, required: true

  defp disconnect_button(assigns) do
    ~H"""
    <.button
      type="button"
      variant="link"
      accent="rust"
      size="small"
      class="px-1.75"
      phx-click="disconnect"
      phx-value-transaction_id={@transaction_id}
      aria-label={gettext("Undo matching")}
      title={gettext("Undo matching")}
    >
      <.figma_icon name="return" class="size-4" />
    </.button>
    """
  end

  attr :invoice, CostInvoice, required: true
  attr :account_change, :any, default: nil

  defp transfer_details(assigns) do
    ~H"""
    <.live_component
      :if={Money.positive?(@invoice.outstanding_amount)}
      id="bank-transfer-modal"
      module={BankTransferModal}
      invoice={@invoice}
      amount={@invoice.outstanding_amount}
      account_change={@account_change}
    />
    """
  end

  attr :invoice, CostInvoice, required: true
  attr :bank_connected?, :boolean, required: true

  defp status_badge(assigns) do
    skipped = InvoicePage.skipped_badge(assigns.bank_connected?, refund?(assigns.invoice))

    {tone, label} =
      cond do
        assigns.invoice.skip_invoicing ->
          skipped

        InvoicePage.partly_paid?(assigns.invoice) ->
          {"partial", pgettext("invoice status", "Partly paid")}

        assigns.invoice.transactions != [] ->
          matched_badge(assigns.invoice)

        InvoicePage.paid_before_issue?(assigns.invoice) ->
          {"success", pgettext("invoice status", "Paid")}

        overpaid?(assigns.invoice) ->
          {"neutral", gettext("Expected refund")}

        refund?(assigns.invoice) ->
          {"neutral", gettext("Correction")}

        overdue?(assigns.invoice) ->
          {"danger", gettext("Overdue")}

        true ->
          {"neutral", gettext("Awaiting payment")}
      end

    assigns = assign(assigns, tone: tone, label: label)

    ~H"""
    <InvoicePage.status_badge tone={@tone}>
      <InvoicePage.paid_ring :if={@tone == "partial"} invoice={@invoice} />
      {@label}
    </InvoicePage.status_badge>
    """
  end

  # What the linked transfers settle.
  defp matched_badge(invoice) do
    cond do
      refund_due?(invoice) -> {"neutral", gettext("Expected refund")}
      refunded?(invoice) -> {"success", pgettext("invoice status", "Refunded")}
      Refund.missing_payment(invoice) -> {"neutral", gettext("Awaiting payment")}
      true -> {"success", pgettext("invoice status", "Paid")}
    end
  end

  # Without a bank a skipped invoice counts as paid, or as refunded.
  defp amount_label(%{skip_invoicing: true, transactions: []} = invoice, false = _bank_connected?) do
    if refund?(invoice),
      do: pgettext("invoice amount", "Refunded"),
      else: pgettext("invoice amount", "Paid")
  end

  defp amount_label(invoice, _bank_connected?) do
    cond do
      refund_due?(invoice) ->
        gettext("Total to refund")

      refunded?(invoice) ->
        pgettext("invoice amount", "Refunded")

      payment_missing?(invoice) ->
        gettext("To pay")

      invoice.transactions != [] or InvoicePage.paid_before_issue?(invoice) ->
        pgettext("invoice amount", "Paid")

      refund?(invoice) ->
        gettext("Total to refund")

      true ->
        gettext("To pay")
    end
  end

  # A part was paid and the rest is still to be.
  defp payment_missing?(invoice) do
    Refund.missing_payment(invoice) != nil or
      (InvoicePage.partly_paid?(invoice) and not invoice.skip_invoicing)
  end

  # The seller refunds a cost invoice with a positive amount: mostly a correction.
  defp refund?(invoice), do: Money.positive?(invoice.effective_amount)

  # A transfer is linked, but the seller still owes money: a correction came after the payment, or only a
  # part was refunded.
  defp refund_due?(invoice), do: invoice.transactions != [] and Refund.owed(invoice) != nil

  defp refunded?(invoice) do
    refund?(invoice) and Enum.any?(invoice.transactions, &incoming?/1) and
      Refund.owed(invoice) == nil
  end

  defp total(invoice) do
    cond do
      not invoice.skip_invoicing and InvoicePage.partly_paid?(invoice) ->
        Money.negate!(invoice.outstanding_amount)

      invoice.transactions == [] ->
        invoice.effective_amount

      true ->
        Refund.owed(invoice) || Refund.missing_payment(invoice) || invoice.effective_amount
    end
  end

  # The seller sent it, so it is a refund.
  defp incoming?(transaction), do: Money.positive?(transaction.amount)

  # The refund comes from the document itself, whose advances or earlier overpayment exceed it.
  defp overpaid?(invoice), do: refund?(invoice) and states_refund?(invoice)

  defp states_refund?(invoice),
    do: Money.positive?(invoice.amount) and invoice.invoice_type not in [:kor, :kor_zal, :kor_roz]

  # An invoice may name an account although it is paid by card or in cash.
  defp to_transfer?(invoice) do
    open?(invoice) and Money.negative?(invoice.effective_amount) and
      invoice.effective_payment_method in [nil, :bank_transfer]
  end

  defp open?(invoice) do
    not invoice.skip_invoicing and not InvoicePage.paid_before_issue?(invoice) and
      (invoice.transactions == [] or InvoicePage.partly_paid?(invoice))
  end

  defp overdue?(invoice), do: open?(invoice) and past_due?(invoice)

  # A refund or a cancelled invoice has no date the company would be late with.
  defp past_due?(invoice) do
    Money.negative?(invoice.effective_amount) and not InvoicePage.paid_before_issue?(invoice) and
      invoice.effective_due_date != nil and
      Date.before?(invoice.effective_due_date, LocalDate.today())
  end

  # The net amount of a PLN invoice whose VAT was read from the document.
  # An overpaid invoice states what is left to refund, not its gross.
  defp net_amount(%{vat_amount: vat, effective_amount: %Money{currency: :PLN} = gross} = invoice) when vat != nil do
    if !states_refund?(invoice), do: Money.sub!(Money.abs(gross), Money.new(:PLN, vat))
  end

  defp net_amount(_invoice), do: nil

  defp item_names(invoice), do: for(%{"name" => name} <- invoice.items_list, is_binary(name), do: name)

  # The description is Firmowid's until the user writes their own text.
  defp own_description?(invoice), do: invoice.internal_note not in [nil, ""] and invoice.description != ""

  defp description_text(%{internal_note: note, description: description}) when note in [nil, ""], do: description

  defp description_text(invoice), do: invoice.internal_note

  attr :invoice, CostInvoice, required: true

  defp preview(assigns) do
    invoice = assigns.invoice
    preview_type = preview_type(invoice.blob)

    assigns = %{
      preview_url: invoice.blob && invoice.blob.url,
      id: invoice.id,
      pdf_url: Navigation.cost_invoice_pdf_preview_path(invoice)
    }

    case preview_type do
      :pdf ->
        ~H"""
        <.link
          kind="unstyled"
          external={@preview_url}
          target="_blank"
          aria-label={gettext("Open invoice preview in a new tab")}
        >
          <div
            id={"invoice-preview-#{@id}"}
            data-pdf-url={@preview_url}
            phx-update="ignore"
            phx-hook="PDFViewer"
            class="h-fit max-h-[80vh] w-full overflow-hidden bg-white"
          >
            <.document_status loading>{gettext("Loading document...")}</.document_status>
            <.document_status data-pdf-error role="alert" hidden>
              {gettext("The file of this invoice is unavailable.")}
            </.document_status>
          </div>
        </.link>
        """

      :xml ->
        ~H"""
        <.link
          kind="unstyled"
          redirect={@pdf_url}
          target="_blank"
          rel="noopener"
          class="block cursor-pointer"
          aria-label={gettext("Open invoice preview in a new tab")}
        >
          <InvoiceDetails.scalable_invoice_preview id={"invoice-scaler-#{@id}"}>
            <div
              id={"invoice-preview-#{@id}"}
              data-fa3-url={@preview_url}
              data-pdf-url={@pdf_url}
              phx-update="ignore"
              phx-hook="FA3Viewer"
              class="pointer-events-none size-full"
            >
              <.document_status loading>{gettext("Loading document...")}</.document_status>
              <.document_status data-pdf-error role="alert" hidden>
                {gettext("The file of this invoice is unavailable.")}
              </.document_status>
            </div>
          </InvoiceDetails.scalable_invoice_preview>
        </.link>
        """

      :image ->
        ~H"""
        <.link
          kind="unstyled"
          external={@preview_url}
          target="_blank"
          aria-label={gettext("Open invoice preview in a new tab")}
        >
          <div
            id={"invoice-preview-#{@id}"}
            phx-update="ignore"
            phx-hook="PhotoViewer"
            class="max-h-[80vh] overflow-x-hidden"
          >
            <img src={@preview_url} alt="" class="mx-auto max-w-full" />
            <.document_status data-pdf-error role="alert" hidden>
              {gettext("The file of this invoice is unavailable.")}
            </.document_status>
          </div>
        </.link>
        """

      :none ->
        ~H"""
        <.document_status>{gettext("No preview")}</.document_status>
        """
    end
  end

  # The quiet line in the preview frame while a document loads, or when there is none:
  # regular small text in the muted grey, with the app's spinner (DESIGN.md, Motion).
  attr :loading, :boolean, default: false
  attr :rest, :global, include: ~w(hidden role)
  slot :inner_block, required: true

  defp document_status(assigns) do
    ~H"""
    <div
      role={@loading && "status"}
      class="flex w-full items-center justify-center gap-2 p-8 text-sm text-grey-600"
      {@rest}
    >
      <Lucideicons.loader_circle :if={@loading} class="size-4 animate-spin" aria-hidden="true" />
      {render_slot(@inner_block)}
    </div>
    """
  end

  # The panel names the document it shows alone; the page's own number is the original invoice's.
  defp panel_title(_invoice, nil), do: gettext("Details")
  defp panel_title(_invoice, :all), do: gettext("Invoice")

  defp panel_title(%{id: id} = invoice, id), do: gettext("Invoice %{number}", number: invoice.invoice_identifier)

  defp panel_title(invoice, id) do
    correction = Enum.find(invoice.correction_invoices, &(&1.id == id))
    gettext("Correction %{number}", number: correction.invoice_identifier)
  end

  defp preview_type(nil), do: :none

  defp preview_type(%{blob_path: path}) when is_binary(path) do
    cond do
      String.ends_with?(path, ".pdf") -> :pdf
      String.ends_with?(path, ".xml") -> :xml
      true -> :image
    end
  end

  defp downloadable_as_pdf?(%{ksef_number: ksef_number}) when not is_nil(ksef_number), do: true
  defp downloadable_as_pdf?(%{blob: blob}), do: preview_type(blob) == :pdf
  defp downloadable_as_pdf?(_invoice), do: false

  # The invoice's analysis category for the summary.
  defp assign_category(socket) do
    %{assigns: assigns} = socket

    assign(socket,
      category:
        if(Map.has_key?(assigns, :invoice),
          do: Analysis.invoice_category(assigns.invoice, assigns.scope)
        )
    )
  end

  @impl true
  def handle_event("show_timeline", _params, socket) do
    {:noreply, assign(socket, show_timeline: true)}
  end

  def handle_event("hide_timeline", _params, socket) do
    {:noreply, assign(socket, show_timeline: false)}
  end

  def handle_event("toggle_document", _params, socket) do
    {:noreply, update(socket, :shown_documents, &InvoiceDetails.toggle_documents/1)}
  end

  def handle_event("restore_description", _params, socket) do
    handle_event("save_internal_note", %{"internal_note" => ""}, socket)
  end

  def handle_event("save_internal_note", %{"internal_note" => internal_note}, socket) do
    case CostInvoice.update_internal_note(socket.assigns.invoice, internal_note, scope: socket.assigns.scope) do
      {:ok, %CostInvoice{} = updated_invoice} ->
        invoice = %{socket.assigns.invoice | internal_note: updated_invoice.internal_note}

        {:noreply,
         socket
         |> assign(:invoice, invoice)
         |> assign(
           :invoices_for_preview,
           Enum.reverse([
             invoice
             | invoice.correction_invoices
           ])
         )}

      {:error, _error} ->
        LiveToast.send_toast(:error, gettext("Could not save the comment."))
        {:noreply, socket}
    end
  end
end
