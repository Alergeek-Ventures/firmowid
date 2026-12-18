defmodule FirmowidWeb.Invoicing.Transactions.Components.ShowComponents do
  @moduledoc """
  Presentational components for the transaction details LiveView, built from the same
  blocks as the invoice page (`FirmowidWeb.Invoicing.Components.InvoicePage`): the band,
  the details panel and the matching panel, whose content follows the transaction's state.
  """

  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.FigmaIcon
  import FirmowidWeb.DesignSystem.Components.InvoicingBadges
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.RecommendationThresholds
  alias Firmowid.Invoicing.SalesInvoice
  alias FirmowidWeb.Analysis.Components.EntryCategories
  alias FirmowidWeb.DesignSystem.Components.Tooltip
  alias FirmowidWeb.Infrastructure.Components.UploadBadge
  alias FirmowidWeb.Invoicing.Components.InvoiceDetails
  alias FirmowidWeb.Invoicing.Components.InvoicePage
  alias FirmowidWeb.Invoicing.Components.MatchingComponents
  alias FirmowidWeb.Invoicing.Transactions.Components.SalaryComponents
  alias FirmowidWeb.Invoicing.Utilities.BankBadges
  alias FirmowidWeb.Invoicing.Utilities.Navigation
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
          <h1 class="truncate text-2xl/tight font-semibold text-grey-900">
            {@transaction.counterparty_display_name}
          </h1>
          <p id="transaction-account-line" class="text-sm/[normal] font-medium text-grey-700">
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

  @doc "Renders the details panel: category, counterparty, title, dates and own account."
  @spec details(map()) :: Rendered.t()
  def details(assigns) do
    assigns = assign(assigns, :income?, income?(assigns.transaction))

    ~H"""
    <InvoicePage.panel id="transaction-details" title={gettext("Details")} class="max-lg:order-2">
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
  attr :salary_suggestions, :list, default: []
  attr :salary_admin?, :boolean, default: false
  attr :expected_salary_amount, :any, default: nil
  attr :payout_variant, :atom, default: nil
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
      expected_amount={@expected_salary_amount}
      payout_variant={@payout_variant}
      admin?={@salary_admin?}
    />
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
    assigns =
      assign(assigns, :cards, linked_invoice_cards(assigns.transaction, assigns.return_to))

    ~H"""
    <InvoicePage.panel
      id="transaction-matching"
      data-state={@state}
      align="start"
      title={matched_title(@state, @cards)}
      class="max-lg:order-2 max-md:px-4"
    >
      <:action>
        <InvoicePage.complete_status
          undo={@state == :matched}
          phx-click="unlink_all"
          aria-label={gettext("Undo matching")}
          title={gettext("Undo matching")}
        />
      </:action>
      <InvoicePage.panel_text :if={@cards != []}>
        {matched_sentence(@transaction, @cards)}
      </InvoicePage.panel_text>
      <div :if={@cards != []} class="flex flex-col gap-2">
        <.matched_card
          :for={card <- @cards}
          card={card}
          accent={accent(@transaction)}
        />
      </div>
      <.options
        transaction={@transaction}
        assistant?={@assistant?}
        can_skip?={false}
        heading?
      >
        <:invoice_upload :for={upload <- @invoice_upload}>{render_slot(upload)}</:invoice_upload>
      </.options>
    </InvoicePage.panel>
    """
  end

  defp matching_state(assigns) do
    assigns = assign(assigns, :salary_first?, assigns.salary_suggestions != [])

    ~H"""
    <InvoicePage.panel
      :if={@invoice_suggestions != [] or @salary_suggestions == []}
      id="transaction-matching"
      data-state="open"
      align="start"
      title={gettext("Match invoice")}
      class="max-lg:order-1 max-md:px-4"
    >
      <InvoicePage.panel_text :if={@invoice_suggestions != []}>
        {proposals_sentence(@transaction)}
      </InvoicePage.panel_text>
      <.invoice_proposals
        :if={@invoice_suggestions != []}
        transaction={@transaction}
        suggestions={@invoice_suggestions}
      />
      <.no_proposals :if={@invoice_suggestions == [] and @salary_suggestions == []} />
      <.options
        :if={!@salary_first?}
        transaction={@transaction}
        assistant?={@assistant?}
        can_skip?={@can_skip?}
      >
        <:invoice_upload :for={upload <- @invoice_upload}>{render_slot(upload)}</:invoice_upload>
      </.options>
    </InvoicePage.panel>
    <SalaryComponents.proposals :if={@salary_suggestions != []} suggestions={@salary_suggestions}>
      <.options
        transaction={@transaction}
        assistant?={@assistant?}
        can_skip?={@can_skip?}
      >
        <:invoice_upload :for={upload <- @invoice_upload}>{render_slot(upload)}</:invoice_upload>
      </.options>
    </SalaryComponents.proposals>
    """
  end

  attr :transaction, Transaction, required: true
  attr :suggestions, :list, required: true

  defp invoice_proposals(assigns) do
    assigns =
      assigns
      |> assign(:green_idx, RecommendationThresholds.highest_green_index(assigns.suggestions))
      |> assign(
        :candidates,
        Enum.map(assigns.suggestions, fn {invoice, score} -> invoice_candidate(invoice, score) end)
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
      <p class="font-medium text-grey-900">{gettext("No proposals")}</p>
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
  slot :invoice_upload

  # "What else can you do?": uploading the invoice, asking the assistant and skipping.
  defp options(assigns) do
    ~H"""
    <div :if={@assistant? or @can_skip? or @invoice_upload != []} class="flex flex-col gap-3 pt-4">
      <h3 :if={@heading?} class="text-sm/normal font-medium text-grey-900">
        {gettext("What else can you do?")}
      </h3>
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

  attr :upload, Phoenix.LiveView.UploadConfig, required: true
  attr :uploading, :integer, required: true, doc: "files still being sent"

  attr :processing, :integer,
    required: true,
    doc: "cost invoice files the organization is still reading"

  @doc "The control of an invoice upload on a transaction's page."
  @spec invoice_upload(map()) :: Rendered.t()
  def invoice_upload(assigns) do
    ~H"""
    <form
      id="transaction-invoice-upload"
      class="relative flex"
      phx-change="upload"
      phx-submit="upload"
      phx-drop-target={@upload.ref}
    >
      <div class="hidden">
        <.live_file_input upload={@upload} />
      </div>
      <.button as="label" for={@upload.ref} variant="outline" size="small">
        {gettext("Upload invoice")}
      </.button>
      <UploadBadge.upload_badge
        id="transaction-invoice-upload-indicator"
        uploading={@uploading}
        processing={@processing}
      />
    </form>
    """
  end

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
          kind="unstyled"
          navigate={@card.navigate}
          class="truncate text-sm/normal font-medium text-grey-900 group-hover:underline after:absolute after:inset-0 after:content-['']"
        >
          {@card.title}
        </.link>
        <div class="flex min-w-0 flex-col gap-0.5">
          <p class="truncate text-xs/[1.4] font-medium text-grey-500">{@card.meta}</p>
          <p :if={@card.note} class="truncate text-xs/[1.4] font-medium text-grey-500">
            {@card.note}
          </p>
        </div>
      </div>
      <p class={[
        "text-sm/normal font-medium whitespace-nowrap",
        if(@accent == "rust", do: "text-rust-700", else: "text-teal-700")
      ]}>
        {@card.amount}
      </p>
    </div>
    """
  end

  defp state(%Transaction{has_salary?: true}), do: :salary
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

  defp matched_sentence(transaction, [_one]) do
    if income?(transaction),
      do: gettext("This payment paid the invoice below. Not the right one? Undo the matching."),
      else: gettext("This transfer paid the invoice below. Not the right one? Undo the matching.")
  end

  defp matched_sentence(transaction, _cards) do
    if income?(transaction),
      do: gettext("This payment paid the invoices below. Not the right ones? Undo the matching."),
      else: gettext("This transfer paid the invoices below. Not the right ones? Undo the matching.")
  end

  defp proposals_sentence(transaction) do
    if income?(transaction),
      do:
        gettext("These sales invoices may be paid by this payment. Pick the right one and Firmowid will mark it as paid."),
      else:
        gettext("These cost invoices may relate to this transfer. Pick the right one and Firmowid will mark it as paid.")
  end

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

  defp linked_invoice_cards(transaction, return_to) do
    invoice_return_to = Navigation.transaction_show_path(transaction, return_to)

    Enum.map(transaction.sales_invoices, &sales_invoice_card(&1, invoice_return_to)) ++
      Enum.map(transaction.cost_invoices, &cost_invoice_card(&1, invoice_return_to))
  end

  defp invoice_candidate(%CostInvoice{} = invoice, score) do
    %{
      id: invoice.id,
      name: invoice.effective_seller_display_name,
      meta: invoice_information(invoice.invoice_identifier, issued(invoice.issue_date)),
      meta_extra: blank_to_nil(invoice.description),
      amount: invoice.effective_amount,
      score: score
    }
  end

  defp invoice_candidate(%SalesInvoice{} = invoice, score) do
    %{
      id: invoice.id,
      name: invoice.effective_buyer_display_name_label,
      meta: invoice_information(invoice.invoice_number, issued(invoice.issue_date)),
      meta_extra: blank_to_nil(first_sales_item_name(invoice)),
      amount: invoice.effective_amount_due,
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

  defp issued(nil), do: nil
  defp issued(date), do: gettext("issued %{date}", date: date)

  defp sales_invoice_card(%SalesInvoice{} = invoice, return_to) do
    %{
      id: invoice.id,
      navigate: Navigation.sales_invoice_show_path(invoice, return_to),
      title: card_title(invoice.invoice_number, invoice.effective_buyer_display_name_label),
      meta: invoice_information(gettext("Sales invoice"), issued(invoice.issue_date)),
      note: sales_item_note(invoice),
      amount: invoice.effective_amount_due
    }
  end

  defp cost_invoice_card(%CostInvoice{} = invoice, return_to) do
    %{
      id: invoice.id,
      navigate: Navigation.cost_invoice_show_path(invoice, return_to),
      title: card_title(invoice.invoice_identifier, invoice.effective_seller_display_name),
      meta:
        invoice_information(
          gettext("Cost invoice"),
          cost_invoice_source(invoice),
          issued(invoice.issue_date)
        ),
      note: nil,
      amount: invoice.effective_amount
    }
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
