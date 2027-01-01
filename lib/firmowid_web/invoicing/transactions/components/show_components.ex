defmodule FirmowidWeb.Invoicing.Transactions.Components.ShowComponents do
  @moduledoc """
  Presentational components for the transaction details LiveView, built from the same
  blocks as the invoice page (`FirmowidWeb.Invoicing.Components.InvoicePage`): the band,
  the details panel and the matching panel, whose content follows the transaction's state.
  """

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.FigmaIcon
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.InvoicingBadges
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.Windowing
  alias Firmowid.Invoicing.RecommendationThresholds
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CollectivePayment
  alias Firmowid.LocalDate
  alias FirmowidWeb.Analysis.Components.EntryCategories
  alias FirmowidWeb.DesignSystem.Components.Tooltip
  alias FirmowidWeb.Invoicing.Components.InvoiceDetails
  alias FirmowidWeb.Invoicing.Components.InvoicePage
  alias FirmowidWeb.Invoicing.Components.MatchingComponents
  alias FirmowidWeb.Invoicing.Transactions.Components.DelegationComponents
  alias FirmowidWeb.Invoicing.Transactions.Components.RefundComponents
  alias FirmowidWeb.Invoicing.Transactions.Components.SalaryComponents
  alias FirmowidWeb.Invoicing.Utilities.BankBadges
  alias FirmowidWeb.Invoicing.Utilities.Navigation
  alias FirmowidWeb.Search.Components.SearchButton
  alias Phoenix.LiveView.Rendered

  attr :transaction, Transaction, required: true

  @doc "Renders the band: the bank card, the counterparty with the account line, and the amount."
  @spec header(map()) :: Rendered.t()
  def header(assigns) do
    ~H"""
    <div class={[
      "flex flex-col gap-4 p-4 lg:flex-row lg:items-center lg:justify-between lg:px-8 lg:pt-8 lg:pb-6",
      if(accent(@transaction) == "rust", do: "bg-rust-200", else: "bg-teal-200")
    ]}>
      <div class="flex min-w-0 items-center gap-3">
        <.account_badge account={Map.get(@transaction, :bank_account)} />
        <div class="flex min-w-0 flex-col">
          <h1 class="truncate role-subpage-title">
            {@transaction.counterparty_display_name}
          </h1>
          <p id="transaction-account-line" class="text-sm role-secondary">
            {account_line(@transaction)}
          </p>
        </div>
      </div>
      <span class="sr-only">{gettext("Transaction amount")}</span>
      <InvoicePage.summary_amount
        id="transaction-amount"
        accent={accent(@transaction)}
        amount={@transaction.signed_amount}
      />
    </div>
    """
  end

  attr :account, :any, required: true, doc: "the bank account (institution) the transaction is on"

  # Figma shows the full 72×42 card scaled to 78.857×46, so the card is scaled uniformly by 46/42.
  defp account_badge(assigns) do
    ~H"""
    <div class="h-[46px] w-[78.857px] shrink-0">
      <.bank_badge institution={@account} class="origin-top-left scale-[1.095238]" />
    </div>
    """
  end

  attr :transaction, Transaction, required: true
  attr :scope, :map, required: true
  attr :category?, :boolean, default: false, doc: "whether the category row shows"

  attr :uploading, :integer,
    default: 0,
    doc: "files uploaded from this transaction's page that are still being sent or read"

  @doc "Renders the details panel: category, counterparty, title, dates and own account."
  @spec details(map()) :: Rendered.t()
  def details(assigns) do
    assigns = assign(assigns, :income?, income?(assigns.transaction))

    ~H"""
    <InvoicePage.panel id="transaction-details" title={gettext("Details")} class="max-lg:order-2">
      <:aside :if={@uploading > 0}>
        <%!-- A proposal: Figma shows only the singular, the count for several files is ours. --%>
        <p
          id="transaction-upload-status"
          role="status"
          class="flex items-center gap-1.5 text-xs role-secondary whitespace-nowrap"
        >
          <%!-- The upload badge's pulse (rust-600, Tailwind's pulse); it stands still under reduced motion. --%>
          <span
            class="size-2 shrink-0 rounded-full bg-rust-600 motion-safe:animate-pulse"
            aria-hidden="true"
          ></span>
          {ngettext("Uploading a document…", "Uploading %{count} documents…", @uploading)}
        </p>
      </:aside>
      <div class="flex flex-col">
        <InvoicePage.detail_row :if={@category?} label={gettext("Category")} closed stacked>
          <:label_extra>
            <Tooltip.tooltip
              id="transaction-category-hint"
              text={EntryCategories.explanation(@transaction)}
              variant="hint"
              placement="bottom"
              class="mt-0.5"
            >
              <span
                tabindex="0"
                role="img"
                aria-label={EntryCategories.explanation(@transaction)}
                class="text-grey-500 hover:text-grey-700"
              >
                <.figma_icon name="info" class="size-4" />
              </span>
            </Tooltip.tooltip>
          </:label_extra>
          <.live_component
            module={EntryCategories}
            id="transaction-categories"
            entry={@transaction}
            scope={@scope}
            mode={:row}
          />
        </InvoicePage.detail_row>
        <InvoicePage.detail_row
          label={if(@income?, do: gettext("Sender"), else: gettext("Recipient"))}
          value={present(meaningful(counterparty_name(@transaction)))}
          note={counterparty_account(@transaction)}
          closed
          stacked
        />
        <InvoicePage.detail_row
          label={pgettext("transaction page", "Transfer description")}
          value={present(meaningful(@transaction.remittance_information_unstructured))}
          closed
          stacked
        />
        <InvoicePage.detail_row
          label={pgettext("transaction page", "Performed")}
          value={present(@transaction.value_date)}
          closed
          stacked
        />
        <InvoicePage.detail_row
          label={gettext("Booked")}
          value={present(@transaction.booking_date)}
          closed
          stacked
        />
        <InvoicePage.detail_row
          label={if(@income?, do: gettext("To account"), else: gettext("From account"))}
          value={bank_account_name(@transaction)}
          note={own_iban(@transaction)}
          closed
          stacked
        />
      </div>
    </InvoicePage.panel>
    """
  end

  attr :transaction, Transaction, required: true
  attr :can_write, :boolean, default: false

  @doc "Renders the comment panel, in the ledger colour of the transaction."
  @spec description(map()) :: Rendered.t()
  def description(assigns) do
    ~H"""
    <InvoicePage.panel
      id="transaction-description"
      title={gettext("Internal description")}
      class="max-lg:order-3"
    >
      <InvoiceDetails.internal_note_form
        internal_note={@transaction.internal_note}
        can_write={@can_write}
        accent={accent(@transaction)}
        outlined={income?(@transaction)}
      />
    </InvoicePage.panel>
    """
  end

  attr :transaction, Transaction, required: true
  attr :return_to, :string, default: nil
  attr :assistant?, :boolean, default: false, doc: "whether the plan offers the assistant"
  attr :can_skip?, :boolean, default: false, doc: "whether the user may skip or restore matching"
  attr :invoice_suggestions, :list, default: []

  attr :collective, :map,
    default: nil,
    doc: "the invoices the title of the transfer names, when there are several (`CollectivePayment`)"

  attr :salary_suggestions, :list, default: []
  attr :delegation_suggestions, :list, default: []
  attr :refund_suggestions, :list, default: []

  attr :next_invoice, :any,
    default: nil,
    doc: "the client's invoice the rest of an overpaid transfer may pay next"

  attr :salary_admin?, :boolean, default: false
  attr :gross_salary_amount, :any, default: nil
  attr :expected_salary_amount, :any, default: nil
  attr :payout_variant, :atom, default: nil
  slot :invoice_search, doc: "the search for an invoice Firmowid has not proposed"
  slot :invoice_upload, doc: "the control for uploading the invoice for this transaction"

  @doc "Renders the matching panel for the state of the transaction."
  @spec matching(map()) :: Rendered.t()
  def matching(assigns) do
    assigns = assign(assigns, :state, state(assigns.transaction))
    matching_state(assigns)
  end

  defp matching_state(%{state: :salary} = assigns) do
    ~H"""
    <SalaryComponents.matched
      transaction={@transaction}
      gross_amount={@gross_salary_amount}
      expected_amount={@expected_salary_amount}
      payout_variant={@payout_variant}
      admin?={@salary_admin?}
    />
    """
  end

  defp matching_state(%{state: :delegation} = assigns) do
    ~H"""
    <DelegationComponents.matched transaction={@transaction} admin?={@salary_admin?} />
    """
  end

  defp matching_state(%{state: :refund} = assigns) do
    ~H"""
    <RefundComponents.matched transaction={@transaction} return_to={@return_to} />
    """
  end

  defp matching_state(%{state: :skipped} = assigns) do
    ~H"""
    <InvoicePage.panel
      id="transaction-matching"
      data-state="skipped"
      title={gettext("Transaction skipped")}
      class="max-lg:order-2 max-md:px-4"
    >
      <InvoicePage.option_row>
        {gettext("Firmowid is not looking for a document for this transaction.")}
        <br :if={@can_skip?} />
        <%= if @can_skip? do %>
          {gettext("Undo this if you do have one.")}
        <% end %>
        <:control :if={@can_skip?}>
          <InvoicePage.document_status skipped phx-click="toggle-invoicing" />
        </:control>
      </InvoicePage.option_row>
    </InvoicePage.panel>
    """
  end

  defp matching_state(%{state: state} = assigns) when state in [:matched, :expected] do
    %{transaction: transaction, return_to: return_to, collective: collective} = assigns

    assigns =
      assign(assigns,
        cards: linked_cards(transaction, return_to),
        split?: split?(transaction) or (state == :matched and collective != nil),
        invoice_return_to: Navigation.transaction_show_path(transaction, return_to)
      )

    ~H"""
    <InvoicePage.panel
      id="transaction-matching"
      data-state={@state}
      align="start"
      title={matched_title(@state, @cards)}
      class={["max-md:px-4", if(@split?, do: "max-lg:order-1", else: "max-lg:order-2")]}
    >
      <:action>
        <InvoicePage.complete_status
          undo={@state == :matched}
          phx-click="unlink_all"
          aria-label={gettext("Undo matching")}
          title={gettext("Undo matching")}
        />
      </:action>
      <InvoicePage.panel_text :if={!@split? and @cards != []}>
        {matched_sentence(@state, @transaction, @cards)}
      </InvoicePage.panel_text>
      <div :if={@split?} id="paid-invoices" class="flex flex-col">
        <.paid_invoice
          :for={invoice <- @transaction.sales_invoices ++ @transaction.cost_invoices}
          invoice={invoice}
          paid={paid_part(@transaction, invoice)}
          return_to={@invoice_return_to}
        />
        <%= if @collective do %>
          <.paid_invoice
            :for={invoice <- not_linked(@collective.lines, @transaction)}
            invoice={invoice}
            paid={Money.new!(@transaction.amount.currency, 0)}
            return_to={@invoice_return_to}
          />
          <.unresolved_invoices numbers={@collective.unresolved} />
        <% end %>
      </div>
      <div :if={!@split? and @cards != []} class="flex flex-col gap-2">
        <.matched_card
          :for={card <- @cards}
          card={card}
          accent={accent(@transaction)}
        />
      </div>
      <RefundComponents.overpayment
        :if={@transaction.overpaid?}
        transaction={@transaction}
        next_invoice={@next_invoice}
      />
      <div :if={@transaction.refunds != []} id="refunds" class="flex flex-col">
        <RefundComponents.transfer_row
          :for={refund <- @transaction.refunds}
          transaction={refund}
          title={gettext("Refund of an overpayment")}
          return_to={@invoice_return_to}
        />
      </div>
      <%!-- No invoice can be linked to a transfer that meets an expected payment
           (`invoice_matchable?`), so there the assistant has nothing to look for and an
           upload nothing to link to. --%>
      <InvoicePage.more_options :if={@split? and @state == :matched and @assistant?} id="more-options">
        <.options
          transaction={@transaction}
          assistant?={@assistant? and @state == :matched}
          question={
            gettext("Find more invoices this transaction pays, also those Firmowid did not propose.")
          }
          can_skip?={false}
        >
          <:invoice_upload :for={upload <- @invoice_upload}>{render_slot(upload)}</:invoice_upload>
        </.options>
      </InvoicePage.more_options>
      <.options
        :if={!@split?}
        transaction={@transaction}
        assistant?={@assistant? and @state == :matched}
        question={
          gettext("Find more invoices this transaction pays, also those Firmowid did not propose.")
        }
        can_skip?={false}
        heading?
      >
        <:invoice_upload :for={upload <- @invoice_upload} :if={@state == :matched}>
          {render_slot(upload)}
        </:invoice_upload>
      </.options>
    </InvoicePage.panel>
    """
  end

  defp matching_state(%{collective: %{lines: lines}} = assigns) do
    listed = MapSet.new(lines, & &1.invoice.id)

    assigns =
      assigns
      |> assign(:payable, length(CollectivePayment.links(assigns.collective)))
      |> assign(:exact?, CollectivePayment.exact?(assigns.collective))
      |> assign(
        :return_to,
        Navigation.transaction_show_path(assigns.transaction, assigns.return_to)
      )
      |> assign(
        :others,
        Enum.reject(assigns.invoice_suggestions, fn {invoice, _score} -> invoice.id in listed end)
      )

    ~H"""
    <InvoicePage.panel
      id="transaction-matching"
      data-state="collective"
      align="start"
      title={gettext("One payment for several invoices")}
      class="max-lg:order-1 max-md:px-4"
    >
      <InvoicePage.panel_text>
        {collective_sentence(@collective)}
      </InvoicePage.panel_text>
      <div id="collective-invoices" class="flex flex-col">
        <.split_lines lines={@collective.lines} return_to={@return_to} />
        <.unresolved_invoices numbers={@collective.unresolved} />
      </div>
      <p
        :if={@collective.difference && Money.positive?(@collective.difference)}
        id="collective-overpayment"
        class="flex items-baseline justify-between gap-4 border-t border-grey-200 pt-4 text-base text-grey-900"
      >
        {gettext("Overpayment")}
        <span class="font-semibold whitespace-nowrap">{@collective.difference}</span>
      </p>
      <.button
        :if={@payable > 0}
        id="settle-collective"
        type="button"
        phx-click="settle_collective"
        variant="primary"
        accent={accent(@transaction)}
        class="max-sm:w-full sm:self-start"
      >
        {if @exact?,
          do: ngettext("Settle %{count} invoice", "Settle %{count} invoices", @payable),
          else: gettext("Approve the split")}
      </.button>
      <.invoice_proposals
        :if={(@payable == 0 or @collective.unresolved != []) and @others != []}
        transaction={@transaction}
        suggestions={@others}
      />
      <InvoicePage.more_options
        :if={@assistant? or @can_skip? or @invoice_search != []}
        id="more-options"
      >
        <.options transaction={@transaction} assistant?={@assistant?} can_skip?={@can_skip?}>
          <:invoice_search :for={search <- @invoice_search}>{render_slot(search)}</:invoice_search>
        </.options>
      </InvoicePage.more_options>
    </InvoicePage.panel>
    """
  end

  defp matching_state(%{refund_suggestions: [_ | _]} = assigns) do
    ~H"""
    <RefundComponents.proposals suggestions={@refund_suggestions}>
      <.invoice_proposals
        :if={@invoice_suggestions != []}
        transaction={@transaction}
        suggestions={@invoice_suggestions}
      />
      <.options transaction={@transaction} assistant?={@assistant?} can_skip?={@can_skip?}>
        <:invoice_search :for={search <- @invoice_search}>{render_slot(search)}</:invoice_search>
        <:invoice_upload :for={upload <- @invoice_upload}>{render_slot(upload)}</:invoice_upload>
      </.options>
    </RefundComponents.proposals>
    """
  end

  defp matching_state(assigns) do
    # The last panel carries the other options.
    last_panel =
      cond do
        assigns.salary_suggestions != [] -> :salary
        assigns.delegation_suggestions != [] -> :delegation
        true -> :invoice
      end

    assigns = assign(assigns, :last_panel, last_panel)

    ~H"""
    <InvoicePage.panel
      :if={@invoice_suggestions != [] or @last_panel == :invoice}
      id="transaction-matching"
      data-state="open"
      align="start"
      title={gettext("Match invoice")}
      class="max-lg:order-1 max-md:px-4"
    >
      <InvoicePage.panel_text :if={@invoice_suggestions != []}>
        {proposals_sentence(@transaction, @invoice_suggestions)}
      </InvoicePage.panel_text>
      <.invoice_proposals
        :if={@invoice_suggestions != []}
        transaction={@transaction}
        suggestions={@invoice_suggestions}
      />
      <.no_proposals :if={@invoice_suggestions == []} />
      <.options
        :if={@last_panel == :invoice}
        transaction={@transaction}
        assistant?={@assistant?}
        can_skip?={@can_skip?}
      >
        <:invoice_search :for={search <- @invoice_search}>{render_slot(search)}</:invoice_search>
        <:invoice_upload :for={upload <- @invoice_upload}>{render_slot(upload)}</:invoice_upload>
      </.options>
    </InvoicePage.panel>
    <DelegationComponents.proposals
      :if={@delegation_suggestions != []}
      suggestions={@delegation_suggestions}
      accent={accent(@transaction)}
    >
      <.options
        :if={@last_panel == :delegation}
        transaction={@transaction}
        assistant?={@assistant?}
        can_skip?={@can_skip?}
      >
        <:invoice_search :for={search <- @invoice_search}>{render_slot(search)}</:invoice_search>
        <:invoice_upload :for={upload <- @invoice_upload}>{render_slot(upload)}</:invoice_upload>
      </.options>
    </DelegationComponents.proposals>
    <SalaryComponents.proposals :if={@salary_suggestions != []} suggestions={@salary_suggestions}>
      <.options
        transaction={@transaction}
        assistant?={@assistant?}
        can_skip?={@can_skip?}
      >
        <:invoice_search :for={search <- @invoice_search}>{render_slot(search)}</:invoice_search>
        <:invoice_upload :for={upload <- @invoice_upload}>{render_slot(upload)}</:invoice_upload>
      </.options>
    </SalaryComponents.proposals>
    """
  end

  attr :lines, :list, required: true
  attr :return_to, :string, required: true

  # The proposed split: how much each invoice the title names gets.
  defp split_lines(assigns) do
    ~H"""
    <InvoicePage.paid_share
      :for={line <- @lines}
      id={"collective-invoice-#{line.invoice.id}"}
      name={line.invoice.invoice_number}
      navigate={Navigation.sales_invoice_show_path(line.invoice, @return_to)}
      paid={line.part || line.due}
      total={line.due}
      note={invoice_information(due_note(line.invoice.effective_due_date), stated_note(line))}
      remark={split_remark(line)}
    />
    """
  end

  defp split_remark(%{invoice: %{reconciliation_status: status}}) when status != :pending, do: gettext("Already settled")

  defp split_remark(%{part: %Money{} = part, due: due}) do
    if Money.equal?(part, due),
      do: gettext("in full"),
      else: gettext("of %{amount}", amount: due)
  end

  # A transfer in another currency.
  defp split_remark(_line), do: gettext("in full")

  # The payer may state more than the invoice needs.
  defp stated_note(%{paid: %Money{} = paid, part: part}) do
    if part != paid, do: gettext("The payer stated %{amount} for this invoice", amount: paid)
  end

  defp stated_note(_line), do: nil

  attr :numbers, :list, required: true

  # The numbers from the title that Firmowid has no payable invoice for.
  defp unresolved_invoices(assigns) do
    ~H"""
    <div
      :for={number <- @numbers}
      id={"collective-missing-#{number}"}
      class="flex flex-col gap-1 border-b border-grey-200 py-4 last:border-b-0 last:pb-0"
    >
      <p class="text-base text-grey-900">{gettext("Invoice to check")}</p>
      <p class="text-sm wrap-anywhere text-grey-600">{number}</p>
      <p class="text-sm text-brick-700">
        {gettext("Firmowid does not have it or cannot settle it with a transfer")}
      </p>
    </div>
    """
  end

  attr :invoice, :any, required: true, doc: "a `SalesInvoice` or a `CostInvoice`"

  attr :paid, :any,
    default: nil,
    doc: "the part this transfer paid, `nil` when the link does not say"

  attr :return_to, :string, required: true

  # An invoice of a transfer that paid several, or paid one only in part.
  defp paid_invoice(assigns) do
    invoice = assigns.invoice

    # Skipping an invoice paid in part settles its rest.
    assigns =
      assign(assigns,
        whole: InvoicePage.whole_amount(invoice),
        waits?: Money.positive?(invoice.outstanding_amount) and not invoice.skip_invoicing
      )

    ~H"""
    <div
      id={"matched-invoice-#{@invoice.id}"}
      class="flex items-center justify-between gap-4 border-b border-grey-200 py-3 first:pt-0 last:border-b-0 last:pb-0"
    >
      <div class="flex min-w-0 flex-col gap-1">
        <.link
          kind="unstyled"
          navigate={invoice_show_path(@invoice, @return_to)}
          class="truncate text-base text-grey-900 hover:underline"
        >
          {invoice_title(@invoice)}
        </.link>
        <p class="text-sm text-grey-600">
          {if @paid && !Money.equal?(@paid, @whole),
            do: gettext("%{paid} of %{total}", paid: @paid, total: @whole),
            else: @whole}
        </p>
      </div>
      <InvoicePage.status_badge
        id={"paid-invoice-status-#{@invoice.id}"}
        large
        tone={if(@waits?, do: "partial", else: "success")}
      >
        <InvoicePage.paid_ring :if={@waits?} invoice={@invoice} />
        {if @waits?,
          do:
            pgettext("invoice status", "%{amount} left",
              amount: InvoicePage.short_amount(@invoice.outstanding_amount)
            ),
          else: pgettext("invoice status", "Paid")}
      </InvoicePage.status_badge>
    </div>
    """
  end

  defp invoice_show_path(%SalesInvoice{} = invoice, return_to), do: Navigation.sales_invoice_show_path(invoice, return_to)

  defp invoice_show_path(%CostInvoice{} = invoice, return_to), do: Navigation.cost_invoice_show_path(invoice, return_to)

  defp invoice_title(%SalesInvoice{} = invoice), do: invoice.invoice_number

  defp invoice_title(%CostInvoice{} = invoice),
    do: card_title(invoice.invoice_identifier, invoice.effective_seller_display_name)

  # A transfer that settled one whole invoice says it with a card; amounts need rows. So do the cards of
  # several cost invoices, which also tell how each was linked, until one of them waits for the rest.
  defp split?(%Transaction{sales_invoices: [], cost_invoices: costs}), do: Enum.any?(costs, & &1.unpaid_rest)

  defp split?(%Transaction{sales_invoices: [_one]} = transaction),
    do: Enum.any?(transaction.sales_invoices, &Money.positive?(&1.outstanding_amount))

  defp split?(%Transaction{}), do: true

  defp paid_part(transaction, %CostInvoice{} = invoice), do: InvoicePage.link_part(invoice, transaction)

  defp paid_part(transaction, invoice),
    do: Enum.find_value(transaction.sales_invoices_join_assoc, &(&1.sales_invoice_id == invoice.id && &1.amount))

  defp not_linked(lines, transaction) do
    linked = MapSet.new(transaction.sales_invoices, & &1.id)
    for %{invoice: invoice} <- lines, invoice.id not in linked, do: invoice
  end

  # Where the split comes from, and why it waits for a person.
  defp collective_sentence(%{unresolved: [_ | _]}),
    do:
      gettext(
        "The payer named these invoices in the title of the transfer. Firmowid cannot settle all of them, so the decision is yours."
      )

  defp collective_sentence(%{lines: lines} = collective) do
    cond do
      Enum.any?(lines, &(&1.invoice.reconciliation_status != :pending)) ->
        gettext(
          "The payer named these invoices in the title of the transfer. Some are already settled, so the decision is yours."
        )

      CollectivePayment.split_by_payer?(collective) ->
        gettext("The payer split it this way in the KSeF collective identifier.")

      CollectivePayment.exact?(collective) ->
        gettext(
          "The payer named these invoices in the title of the transfer. The amounts add up, so you can settle them."
        )

      # The amounts cannot be compared, or what the payer stated is not what came.
      is_nil(collective.difference) or Enum.all?(lines, & &1.paid) ->
        gettext(
          "The payer named these invoices in the title of the transfer. The amounts do not add up, so the decision is yours."
        )

      Money.negative?(collective.difference) ->
        gettext("The payer gave no amounts, so the invoices due the earliest go first.")

      true ->
        gettext("The payment covers all the invoices and leaves an overpayment.")
    end
  end

  attr :transaction, Transaction, required: true
  attr :suggestions, :list, required: true

  defp invoice_proposals(assigns) do
    refunds? = refunds?(assigns.transaction, assigns.suggestions)

    assigns =
      assigns
      |> assign(
        :green_idx,
        RecommendationThresholds.highest_green_index(
          assigns.suggestions,
          &Windowing.amount_fits_link?(&1, assigns.transaction)
        )
      )
      |> assign(
        :candidates,
        Enum.map(assigns.suggestions, fn {invoice, score} ->
          invoice_candidate(invoice, score, refunds?)
        end)
      )

    ~H"""
    <div id="invoice-suggestions" class="flex flex-col gap-2">
      <InvoicePage.proposal_card
        :for={{candidate, index} <- Enum.with_index(@candidates)}
        id={"invoice-suggestion-#{candidate.id}"}
        accent={accent(@transaction)}
        name={candidate.name}
        meta={candidate.meta}
        meta_extra={candidate.meta_extra}
        amount={candidate.amount}
        score={candidate.score}
        score_id={"match-prediction-score-#{candidate.id}"}
        highest_green={@green_idx == index}
        stack
      >
        <:action>
          <.button
            type="button"
            phx-click="connect_invoice"
            phx-value-invoice_id={candidate.id}
            variant={if @green_idx == index, do: "primary", else: "outline"}
            accent={accent(@transaction)}
            size="small"
          >
            {gettext("Match")}
          </.button>
        </:action>
      </InvoicePage.proposal_card>
    </div>
    """
  end

  defp no_proposals(assigns) do
    ~H"""
    <div id="no-proposals" class="flex flex-col gap-1 py-2 text-sm">
      <p class="role-card-title">{gettext("No proposals")}</p>
      <p class="text-grey-700">
        {pgettext(
          "transaction page",
          "Firmowid has not found any invoices yet that could potentially match this transaction."
        )}
      </p>
    </div>
    """
  end

  attr :transaction, Transaction, required: true
  attr :assistant?, :boolean, default: false
  attr :can_skip?, :boolean, default: false
  attr :heading?, :boolean, default: false

  attr :question, :string,
    default: nil,
    doc: "what the assistant is asked instead of the usual question"

  slot :invoice_search
  slot :invoice_upload

  # "What else can you do?": finding or uploading the invoice, asking the assistant and skipping.
  defp options(assigns) do
    ~H"""
    <div
      :if={@assistant? or @can_skip? or @invoice_search != [] or @invoice_upload != []}
      class="flex flex-col gap-3 pt-4"
    >
      <h3 :if={@heading?} class="role-subsection">
        {gettext("What else can you do?")}
      </h3>
      <InvoicePage.option_row :if={@invoice_search != []}>
        {gettext("Know which invoice this transfer paid? Find it and match it.")}
        <:control>{render_slot(@invoice_search)}</:control>
      </InvoicePage.option_row>
      <InvoicePage.option_row :if={@invoice_upload != []}>
        {pgettext(
          "transaction page",
          "Have the invoice for this payment? Upload it as a PDF or a photo. Firmowid links it when it matches the transaction."
        )}
        <:control>{render_slot(@invoice_upload)}</:control>
      </InvoicePage.option_row>
      <InvoicePage.option_row :if={@assistant?}>
        {if @heading?,
          do: gettext("Ask Firmowid to help find more invoices for this transaction."),
          else: pgettext("transaction page", "Ask Firmowid for help with invoices")}
        <:control>
          <MatchingComponents.assistant_button
            id="transaction-assistant"
            subject={MatchingComponents.subject(@transaction)}
            question={
              @question ||
                gettext(
                  "Find the invoices this transaction pays, also among those the proposals do not show."
                )
            }
            accent={accent(@transaction)}
            variant="outline"
          >
            {gettext("Ask")}
          </MatchingComponents.assistant_button>
        </:control>
      </InvoicePage.option_row>
      <InvoicePage.option_row :if={@can_skip?} fixed_text>
        {gettext(
          "Or maybe no invoice fits this transaction? Skip searching for it. Firmowid will mark it as settled outside the system."
        )}
        <:control><InvoicePage.document_status phx-click="toggle-invoicing" /></:control>
      </InvoicePage.option_row>
    </div>
    """
  end

  attr :transaction, Transaction, required: true

  @doc "The button that opens the shared search to choose the invoice the transaction paid."
  @spec invoice_search(map()) :: Rendered.t()
  def invoice_search(assigns) do
    ~H"""
    <.button
      id="find-invoice"
      type="button"
      variant="outline"
      size="small"
      phx-click={SearchButton.open_invoice_choice(@transaction.id)}
      aria-haspopup="dialog"
    >
      {gettext("Find invoice")}
    </.button>
    """
  end

  attr :upload, Phoenix.LiveView.UploadConfig, required: true

  attr :locked?, :boolean,
    required: true,
    doc: "files uploaded from this transaction's page are still being sent or read"

  @doc "The control of an invoice upload on a transaction's page."
  @spec invoice_upload(map()) :: Rendered.t()
  def invoice_upload(assigns) do
    ~H"""
    <form
      id="transaction-invoice-upload"
      class="relative flex"
      phx-change="upload"
      phx-submit="upload"
    >
      <div class="hidden">
        <.live_file_input upload={@upload} disabled={@locked?} />
      </div>
      <.button :if={!@locked?} as="label" for={@upload.ref} variant="outline" size="small">
        {gettext("Upload invoice")}
      </.button>
      <%!-- Figma's Outline button, State=Disabled: the same border, the label in grey-500, no reaction. --%>
      <span
        :if={@locked?}
        id="transaction-invoice-upload-disabled"
        aria-disabled="true"
        class="inline-flex h-7.5 cursor-default items-center justify-center rounded-sm border border-grey-200 px-1.75 py-1.5 text-sm/none font-medium whitespace-nowrap text-grey-500 select-none"
      >
        {gettext("Upload invoice")}
      </span>
    </form>
    """
  end

  attr :id, :string, required: true

  attr :match, :map,
    required: true,
    doc: "how the invoice was linked: source and, when automatic, the score"

  # "98% · matched automatically" with the model's score bars, or just how it was matched.
  defp match_origin(%{match: %{source: :auto_match, confidence_score: score}} = assigns) when is_number(score) do
    ~H"""
    <p class="flex min-w-0 items-center text-xs role-secondary">
      <InvoicePage.match_score id={@id} score={@match.confidence_score} highest_green />
      <span class="truncate whitespace-pre"> · {pgettext("transaction page", "matched automatically")}</span>
    </p>
    """
  end

  defp match_origin(%{match: %{source: source}} = assigns) do
    assigns = assign(assigns, :text, origin_text(source))

    ~H"""
    <p id={@id} class="truncate text-xs role-secondary">{@text}</p>
    """
  end

  defp origin_text(:manual), do: pgettext("transaction page", "Matched manually")

  defp origin_text(:collective_identifier), do: pgettext("transaction page", "Named by the payer in the title")

  # Matched by the history reconciliation, as the only fitting pair, or by an automatic match without a score.
  defp origin_text(_automatic), do: pgettext("transaction page", "Matched automatically")

  attr :card, :map, required: true
  attr :accent, :string, required: true

  # A matched invoice: the whole card links to the invoice.
  defp matched_card(assigns) do
    ~H"""
    <div
      id={"matched-invoice-#{@card.id}"}
      class="group relative flex items-center gap-4 rounded-sm border border-grey-200 py-3 pr-3 pl-4 max-sm:flex-col max-sm:items-stretch max-sm:gap-3"
    >
      <div class="flex min-w-0 flex-1 flex-col gap-1">
        <.link
          :if={@card.navigate}
          kind="unstyled"
          navigate={@card.navigate}
          class="truncate role-card-title group-hover:underline after:absolute after:inset-0 after:content-['']"
        >
          {@card.title}
        </.link>
        <p :if={!@card.navigate} class="truncate role-card-title">
          {@card.title}
        </p>
        <div class="flex min-w-0 flex-col gap-0.5">
          <p class="truncate text-xs role-secondary">{@card.meta}</p>
          <p :if={@card.note} class="truncate text-xs role-secondary">
            {@card.note}
          </p>
          <.match_origin :if={@card.match} id={"match-origin-#{@card.id}"} match={@card.match} />
        </div>
      </div>
      <p class={[
        "role-amount whitespace-nowrap",
        if(@accent == "rust", do: "text-rust-700", else: "text-teal-700")
      ]}>
        {@card.amount}
      </p>
    </div>
    """
  end

  @doc "Whether the matching panel offers the `invoice_upload` slot in the transaction's state."
  @spec offers_invoice_upload?(Transaction.t()) :: boolean()
  def offers_invoice_upload?(transaction),
    do: state(transaction) not in [:expected, :salary, :delegation, :refund, :skipped]

  defp state(%Transaction{has_salary?: true}), do: :salary
  defp state(%Transaction{has_delegation?: true}), do: :delegation
  defp state(%Transaction{has_refunded_transaction?: true}), do: :refund
  defp state(%Transaction{reconciliation_status: :skipped}), do: :skipped

  defp state(%Transaction{reconciliation_status: :matched} = transaction) do
    if transaction.cost_invoices ++ transaction.sales_invoices == [],
      do: :expected,
      else: :matched
  end

  defp state(%Transaction{}), do: :open

  defp matched_title(:expected, _cards), do: gettext("Matched payment")
  defp matched_title(:matched, [_one]), do: gettext("Matched invoice")
  defp matched_title(:matched, _cards), do: gettext("Matched invoices")

  defp matched_sentence(:expected, transaction, _cards) do
    count = length(transaction.expected_transactions)

    if income?(transaction),
      do:
        ngettext(
          "This payment meets the expected payment below.",
          "This payment meets the expected payments below.",
          count
        ),
      else:
        ngettext(
          "This transfer meets the expected payment below.",
          "This transfer meets the expected payments below.",
          count
        )
  end

  # An incoming transfer of cost invoices alone is what their seller gave back.
  defp matched_sentence(:matched, %Transaction{direction: :income, sales_invoices: [], cost_invoices: invoices}, _cards) do
    ngettext(
      "This payment is the seller's refund for the invoice below. Not the right one? Undo the matching.",
      "This payment is the seller's refund for the invoices below. Not the right ones? Undo the matching.",
      length(invoices)
    )
  end

  defp matched_sentence(:matched, transaction, [_one]) do
    if income?(transaction),
      do: gettext("This payment paid the invoice below. Not the right one? Undo the matching."),
      else: gettext("This transfer paid the invoice below. Not the right one? Undo the matching.")
  end

  defp matched_sentence(:matched, transaction, _cards) do
    if income?(transaction),
      do: gettext("This payment paid the invoices below. Not the right ones? Undo the matching."),
      else: gettext("This transfer paid the invoices below. Not the right ones? Undo the matching.")
  end

  defp proposals_sentence(transaction, suggestions) do
    cond do
      not income?(transaction) ->
        gettext("These cost invoices may relate to this transfer. Pick the right one and Firmowid will mark it as paid.")

      not refunds?(transaction, suggestions) ->
        gettext("These sales invoices may be paid by this payment. Pick the right one and Firmowid will mark it as paid.")

      Enum.all?(suggestions, &match?({%CostInvoice{}, _score}, &1)) ->
        ngettext(
          "This payment may be the seller's refund for the invoice below.",
          "This payment may be a seller's refund. Choose the right invoice.",
          length(suggestions)
        )

      true ->
        gettext("This payment may pay a sales invoice or be a seller's refund. Choose the right invoice.")
    end
  end

  # Cost invoices are proposed for an incoming transfer only as refunds.
  defp refunds?(transaction, suggestions),
    do: income?(transaction) and Enum.any?(suggestions, &match?({%CostInvoice{}, _score}, &1))

  defp accent(%Transaction{direction: :income}), do: "teal"
  defp accent(%Transaction{}), do: "rust"

  defp income?(%Transaction{direction: direction}), do: direction == :income

  # The side of the transfer that is not the company's own account.
  defp counterparty_name(%Transaction{direction: :income} = transaction), do: transaction.debtor_name

  defp counterparty_name(transaction), do: transaction.creditor_name

  defp counterparty_account(%Transaction{direction: :income} = transaction),
    do: transaction.debtor_account |> meaningful() |> format_account()

  defp counterparty_account(transaction), do: transaction.creditor_account |> meaningful() |> format_account()

  # The bank sends "N/A" where it has nothing to say; it renders as missing.
  defp meaningful(value) when is_binary(value) do
    trimmed = String.trim(value)
    if trimmed == "" or String.upcase(trimmed) == "N/A", do: nil, else: value
  end

  defp meaningful(_value), do: nil

  # An account number as the bank prints it: country, check digits, then groups of four.
  defp format_account(value) when value in [nil, ""], do: nil

  defp format_account(value) do
    case Regex.run(~r/^([A-Za-z]{2})(\d{2})(\w+)$/, String.replace(value, ~r/\s/, "")) do
      [_all, country, check, rest] ->
        groups = rest |> String.graphemes() |> Enum.chunk_every(4) |> Enum.map(&Enum.join/1)
        Enum.join([country, check | groups], " ")

      nil ->
        value
    end
  end

  # "<bank name when the bank has no card of its own> · <account name> · …<last 4 of the IBAN>"
  defp account_line(%Transaction{} = transaction) do
    [unknown_bank_name(transaction), bank_account_name(transaction), iban_tail(transaction)]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  defp iban_tail(%Transaction{bank_account: %{iban: iban}}) when is_binary(iban) do
    case String.replace(iban, ~r/\s/, "") do
      "" -> nil
      digits -> "…" <> String.slice(digits, -4, 4)
    end
  end

  defp iban_tail(_transaction), do: nil

  # A bank without a card of its own gets the neutral card, so its name stays in the text.
  defp unknown_bank_name(%Transaction{bank_account: %{institution_name: name} = account}) when is_binary(name) do
    if BankBadges.badge_for_institution(account) == "Default", do: name
  end

  defp unknown_bank_name(_transaction), do: nil

  defp own_iban(%Transaction{bank_account: %{iban: iban}}), do: format_account(iban)
  defp own_iban(_transaction), do: nil

  defp bank_account_name(%Transaction{bank_account: %{name: name}}) when is_binary(name) and name != "", do: name

  defp bank_account_name(_transaction), do: gettext("Bank account")

  defp linked_cards(transaction, return_to) do
    invoice_return_to = Navigation.transaction_show_path(transaction, return_to)

    Enum.map(transaction.sales_invoices, &sales_invoice_card(&1, invoice_return_to)) ++
      Enum.map(transaction.cost_invoices, &cost_invoice_card(&1, transaction, invoice_return_to)) ++
      Enum.flat_map(transaction.expected_transactions, fn expected ->
        [
          expected_card(expected, income?(transaction))
          | Enum.map(expected.sales_invoices, fn invoice ->
              # Linked to the expected payment, not to the transaction: how it was matched is not told.
              invoice
              |> sales_invoice_card(invoice_return_to)
              |> Map.merge(%{id: "#{expected.id}-#{invoice.id}", match: nil})
            end)
        ]
      end)
  end

  # An expected payment is no document to open: its card has no link.
  defp expected_card(expected, income?) do
    description = expected.description

    %{
      id: "expected-#{expected.id}",
      navigate: nil,
      title:
        if(income?,
          do: pgettext("transaction page", "Expected income · %{description}", description: description),
          else: pgettext("transaction page", "Expected payment · %{description}", description: description)
        ),
      meta:
        invoice_information(
          expected_kind(expected),
          pgettext("transaction page", "expected %{date}", date: expected.date)
        ),
      note: nil,
      match: expected.transaction_match,
      amount: expected.amount
    }
  end

  defp expected_kind(%{forecast_key: key}) when is_binary(key), do: pgettext("transaction page", "Tax forecast")

  defp expected_kind(%{sales_invoices: [_ | _]}), do: pgettext("transaction page", "Invoice paid on issue")

  defp expected_kind(_expected), do: nil

  # With `refunds?` the transfer came in, so a cost invoice gets a refund, which has no due date to
  # pass, and a sales invoice beside it says that it would be paid.
  defp invoice_candidate(%CostInvoice{} = invoice, score, refunds?) do
    number = invoice.invoice_identifier
    source = cost_invoice_source(invoice)

    %{
      id: invoice.id,
      name: invoice.effective_seller_display_name,
      meta:
        if(refunds?,
          do: invoice_information(gettext("Seller's refund"), number, source),
          else: invoice_information(number, source, cost_due_note(invoice))
        ),
      meta_extra: blank_to_nil(invoice.description),
      amount: ParametrizedResult.invoice_amount(invoice),
      score: score
    }
  end

  defp invoice_candidate(%SalesInvoice{} = invoice, score, refunds?) do
    %{
      id: invoice.id,
      name: invoice.effective_buyer_display_name_label,
      meta:
        invoice_information(
          if(refunds?, do: gettext("Payment for a sale")),
          invoice.invoice_number,
          due_note(invoice.effective_due_date)
        ),
      meta_extra: blank_to_nil(first_sales_item_name(invoice)),
      amount: invoice.outstanding_amount,
      score: score
    }
  end

  defp invoice_information(first, second, third \\ nil) do
    [first, second, third]
    |> Enum.reject(&(&1 in [nil, "", "—"]))
    |> Enum.join(" · ")
  end

  defp blank_to_nil(value) when value in [nil, "", "—"], do: nil
  defp blank_to_nil(value), do: value

  # Nothing is due of an invoice whose seller says it was paid before the issue.
  defp cost_due_note(invoice),
    do: if(Money.positive?(invoice.outstanding_amount), do: due_note(invoice.effective_due_date))

  # "due <date>" until the due date has passed (strictly before today, as on the invoice pages).
  defp due_note(nil), do: nil

  defp due_note(date) do
    if Date.before?(date, LocalDate.today()),
      do: pgettext("transaction page", "overdue"),
      else: gettext("due %{date}", date: date)
  end

  defp issued(nil), do: nil
  defp issued(date), do: gettext("issued %{date}", date: date)

  defp sales_invoice_card(%SalesInvoice{} = invoice, return_to) do
    %{
      id: invoice.id,
      navigate: Navigation.sales_invoice_show_path(invoice, return_to),
      title: card_title(invoice.invoice_number, invoice.effective_buyer_display_name_label),
      meta: invoice_information(gettext("Sales invoice"), issued(invoice.issue_date)),
      note: sales_item_note(invoice),
      match: invoice.transaction_match,
      amount: invoice.effective_amount_due
    }
  end

  defp cost_invoice_card(%CostInvoice{} = invoice, transaction, return_to) do
    whole = InvoicePage.whole_amount(invoice)
    part = paid_part(transaction, invoice)
    part? = part != nil and not Money.equal?(part, whole)

    %{
      id: invoice.id,
      navigate: Navigation.cost_invoice_show_path(invoice, return_to),
      title: card_title(invoice.invoice_identifier, invoice.effective_seller_display_name),
      meta:
        invoice_information(
          if(income?(transaction),
            do: gettext("Seller's refund"),
            else: gettext("Cost invoice")
          ),
          cost_invoice_source(invoice),
          issued(invoice.issue_date)
        ),
      note: if(part?, do: gettext("of %{amount}", amount: whole)),
      match: invoice.transaction_match,
      amount:
        cond do
          income?(transaction) -> refunded(transaction, invoice)
          part? -> Money.negate!(part)
          true -> invoice.effective_amount
        end
    }
  end

  # What the transfer gave back on the invoice. Of a transfer for several it is not known, so the card
  # tells what the invoice was lowered by, or its amount when Firmowid has no document that lowers it.
  defp refunded(%Transaction{sales_invoices: [], cost_invoices: [_one]} = transaction, _invoice), do: transaction.amount

  defp refunded(_transaction, %{amount: amount, effective_amount: effective}) do
    lowered = if Money.positive?(amount), do: effective, else: Money.sub!(effective, amount)
    if Money.positive?(lowered), do: lowered, else: effective
  end

  defp cost_invoice_source(%CostInvoice{} = invoice) do
    case invoice_source_badge_variant(invoice) do
      "cost_ksef" -> gettext("KSeF")
      _external -> pgettext("transaction page", "outside KSeF")
    end
  end

  defp card_title(number, counterparty) do
    case invoice_information(number, counterparty) do
      "" -> "—"
      title -> title
    end
  end

  defp sales_item_note(invoice) do
    case first_sales_item_name(invoice) do
      "—" -> nil
      name -> gettext("On the invoice: %{item}", item: name)
    end
  end

  defp present(nil), do: "—"
  defp present(""), do: "—"
  defp present(value), do: value

  defp first_sales_item_name(%SalesInvoice{sales_invoice_items: [%{name: name} | _]})
       when is_binary(name) and name != "" do
    name
  end

  defp first_sales_item_name(%SalesInvoice{}), do: "—"
end
