defmodule FirmowidWeb.Invoicing.Components.BankTransferModal do
  @moduledoc """
  The payment details of an invoice in Figma's "Duży Modal Container", in sections a
  transfer form asks for them in: the invoice (amount, currency and title), the bank (its
  logo and name, the account, its SWIFT code and, from an imported sales invoice, the bank
  name and account description it states) and the counterparty (initials and name, NIP
  and address), with the KSeF number last. Each detail has its own copy button; details
  the invoice lacks are left out. A cost invoice shows the seller's details to transfer to
  ("Transfer details"), a sales invoice the company's own details for the client
  ("Payment details"). A cost invoice read from a document rather than KSeF may be
  misread, so its details come with a reminder to check them against the invoice; the warning
  about the seller's changed account says so itself and takes the reminder's place.
  """
  use FirmowidWeb, :live_component

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.FigmaIcon
  import FirmowidWeb.DesignSystem.Components.Alert
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.InvoicingBadges
  import FirmowidWeb.Invoicing.Components.SellerAccountWarning

  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.LocalDate
  alias FirmowidWeb.Invoicing.Components.InvoicePage
  alias FirmowidWeb.Invoicing.Utilities.BankBadges

  attr :invoice, :map, required: true

  attr :amount, :any,
    default: nil,
    doc: "the amount due of a sales invoice's latest version, or what is left of an invoice paid in part"

  attr :account_change, :any,
    default: nil,
    doc: "a cost invoice's `SellerAccount.change/0` to warn about before the account is copied"

  @impl true
  def render(assigns) do
    sales? = is_struct(assigns.invoice, SalesInvoice)

    assigns =
      assign(assigns,
        sales?: sales?,
        sections: assigns.invoice |> details(assigns.amount) |> sections(),
        read_from_document?: read_from_document?(assigns.invoice),
        account_change: assigns[:account_change]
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
              <.due_line date={due_date(@invoice)} />
            </p>
          </div>
        </:header>
        <div class="flex flex-col gap-8">
          <.seller_account_warning
            :if={@account_change}
            id="bank-transfer-account-warning"
            change={@account_change}
            read_from_document?={@read_from_document?}
          />
          <.alert
            :if={@read_from_document? and !@account_change}
            id="bank-transfer-verify-alert"
            tone="danger"
          >
            {gettext("Always verify the copied details against the invoice!")}
          </.alert>

          <%!-- A bank or counterparty logo opens a section; rows without one join the section above. --%>
          <div :for={section <- @sections} id={section.id} class="flex flex-col gap-1">
            <div :if={section.header} class="flex items-center gap-3">
              <%= case section.header do %>
                <% {:bank, bank} -> %>
                  <div class="relative h-8 w-12 shrink-0" aria-hidden="true">
                    <.bank_badge
                      bank={bank.badge || "Default"}
                      size="mini"
                      class="origin-top-left scale-[1.3333]"
                    />
                  </div>
                  <span id="transfer-bank-name" class="text-sm font-semibold text-grey-900">
                    {bank.name}
                  </span>
                <% {:counterparty, name} -> %>
                  <span
                    class={[
                      "flex h-8 w-12 shrink-0 items-center justify-center rounded-[2px] text-sm font-semibold",
                      if(@sales?, do: "bg-teal-200 text-teal-900", else: "bg-rust-200 text-rust-900")
                    ]}
                    aria-hidden="true"
                  >
                    {initials(name)}
                  </span>
                  <label for="transfer-recipient" class="sr-only">{gettext("Recipient")}</label>
                  <span
                    id="transfer-recipient"
                    class="min-w-0 flex-1 text-sm font-semibold wrap-anywhere text-grey-900"
                  >
                    {name}
                  </span>
                  <.copy_button id="recipient" label={gettext("Recipient")} value={name} />
              <% end %>
            </div>
            <div class="flex flex-col divide-y divide-grey-200">
              <%= for row <- section.rows do %>
                <div
                  :if={row.id == "amount"}
                  class="flex flex-wrap items-center gap-x-4 gap-y-1 py-2.5"
                >
                  <label for="transfer-amount" class="w-26 shrink-0 text-sm text-grey-600">
                    {gettext("Amount")}
                  </label>
                  <div class="flex min-w-60 flex-1 flex-wrap items-center gap-x-4 gap-y-1">
                    <span class="inline-flex items-center gap-1">
                      <span
                        id="transfer-amount"
                        class="text-sm font-semibold text-grey-900 tabular-nums"
                      >
                        {amount_number(row.value)}
                      </span>
                      <.copy_button
                        id="amount"
                        label={gettext("Amount")}
                        value={Money.to_decimal(row.value)}
                      />
                    </span>
                    <span class="inline-flex items-center gap-1">
                      <label for="transfer-currency" class="sr-only">{gettext("Currency")}</label>
                      <span id="transfer-currency" class="text-sm text-grey-900">
                        {row.value.currency}
                      </span>
                      <.copy_button
                        id="currency"
                        label={gettext("Currency")}
                        value={row.value.currency}
                      />
                    </span>
                  </div>
                </div>
                <.copy_row
                  :if={row.id == "account"}
                  id="account"
                  label={row.label}
                  value={row.value}
                >
                  <span class="font-semibold tabular-nums">{group_account(row.value)}</span>
                </.copy_row>
                <.copy_row
                  :if={row.id not in ["amount", "account"]}
                  id={row.id}
                  label={row.label}
                  value={row.value}
                  class={[if(row.id == "ksef-number", do: "text-grey-600", else: "text-grey-900")]}
                >
                  {row.value}
                  <span
                    :if={row.id == "title" and names_ksef_number?(row.value, @invoice.ksef_number)}
                    id="transfer-title-note"
                    class="text-grey-600"
                  >
                    {gettext(
                      "From 1 January 2027, a transfer between active VAT payers must have the KSeF number in its title."
                    )}
                  </span>
                </.copy_row>
              <% end %>
            </div>
          </div>

          <p class="text-sm text-grey-700">
            <%= if @sales? do %>
              {gettext("Firmowid will match the payment to the invoice on its own.")}
            <% else %>
              {gettext("Firmowid will match the transfer to the invoice on its own.")}
            <% end %>
          </p>
        </div>
      </.modal>
    </span>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, required: true
  attr :class, :any, default: "text-grey-900"
  slot :inner_block, required: true

  # On a narrow screen the value moves under its label rather than squeezing beside it.
  defp copy_row(assigns) do
    ~H"""
    <div class="flex flex-wrap items-center gap-x-4 gap-y-1 py-2.5">
      <label for={"transfer-#{@id}"} class="w-26 shrink-0 text-sm text-grey-600">{@label}</label>
      <div class="flex min-w-60 flex-1 items-center gap-4">
        <div
          id={"transfer-#{@id}"}
          class={["flex min-w-0 flex-1 flex-col text-sm wrap-anywhere", @class]}
        >
          {render_slot(@inner_block)}
        </div>
        <.copy_button id={@id} label={@label} value={@value} />
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :label, :string, required: true
  attr :value, :any, required: true

  defp copy_button(assigns) do
    ~H"""
    <.button
      id={"copy-#{@id}"}
      phx-hook="CopyToClipboard"
      data-copy-text={to_string(@value)}
      type="button"
      variant="ghost"
      size="small"
      class="shrink-0 px-1.75"
      aria-label={gettext("Copy %{field}", field: @label)}
    >
      <span data-copy-label><.figma_icon name="copy" class="size-4" /></span>
      <span data-copy-done class="hidden"><.figma_icon name="check" class="size-4" /></span>
    </.button>
    """
  end

  defp title(true), do: gettext("Payment details")
  defp title(false), do: gettext("Transfer details")

  defp due_date(%SalesInvoice{} = invoice), do: invoice.effective_due_date
  defp due_date(invoice), do: Map.get(invoice, :effective_due_date)

  attr :date, Date, required: true

  # How soon matters most, so it leads: "Za 9 dni · termin 2026-12-19".
  defp due_line(assigns) do
    ~H"""
    <span class="font-semibold">
      {@date |> InvoicePage.days_note(LocalDate.today()) |> String.capitalize()}
    </span>
    · {gettext("due %{date}", date: @date)}
    """
  end

  # Sales invoices are issued in Firmowid; only cost invoices are read from documents.
  defp read_from_document?(%SalesInvoice{}), do: false
  defp read_from_document?(invoice), do: invoice.invoice_source == "document"

  defp details(%SalesInvoice{} = invoice, amount) do
    %{
      amount: amount || invoice.amount,
      title: SalesInvoice.transfer_title(invoice),
      account: invoice.seller_account_number,
      swift: invoice.seller_account_swift,
      bank_name: invoice.seller_account_bank_name,
      account_description: invoice.seller_account_description,
      recipient: invoice.seller_display_name,
      nip: invoice.seller_nip,
      address: invoice.seller_address,
      ksef_number: invoice.ksef_number
    }
  end

  defp details(invoice, amount) do
    %{
      amount: amount || invoice.effective_amount,
      title: CostInvoice.transfer_title(invoice),
      account: invoice.effective_account_number,
      swift: invoice.effective_account_swift,
      bank_name: nil,
      account_description: nil,
      recipient: invoice.effective_seller,
      nip: invoice.effective_seller_nip,
      address: invoice.effective_seller_address,
      ksef_number: invoice.ksef_number
    }
  end

  # The invoice, then the bank, then the counterparty, each section opened by its logo.
  # Without a recognized bank its rows join the invoice's, and the KSeF number, which has
  # no logo, closes the last section. Foreign sellers have no NIP, scans may lack an
  # address or an account, and only KSeF invoices have a KSeF number; a row with nothing
  # to copy is left out.
  defp sections(details) do
    bank = present(details.account) && BankBadges.bank_for_account(details.account)
    recipient = present(details.recipient)
    bank_section = if bank, do: "transfer-bank", else: "transfer-invoice"
    counterparty_section = if recipient, do: "transfer-counterparty", else: bank_section

    sections =
      Enum.reject(
        [
          %{id: "transfer-invoice", header: nil, rows: []},
          bank && %{id: "transfer-bank", header: {:bank, bank}, rows: []},
          recipient &&
            %{id: "transfer-counterparty", header: {:counterparty, recipient}, rows: []}
        ],
        &is_nil/1
      )

    sections
    |> add_rows("transfer-invoice", [
      row("amount", gettext("Amount"), Money.abs(details.amount)),
      row("title", gettext("Title"), details.title)
    ])
    |> add_rows(bank_section, [
      row("account", gettext("Account"), details.account),
      row("swift", "SWIFT", details.swift),
      row("account-bank-name", pgettext("bank account", "Bank"), details.bank_name),
      row("account-description", gettext("Description"), details.account_description)
    ])
    |> add_rows(counterparty_section, [
      row("nip", "NIP", details.nip),
      row("address", gettext("Address"), details.address)
    ])
    |> add_rows(List.last(sections).id, [
      row("ksef-number", gettext("KSeF number"), details.ksef_number)
    ])
  end

  defp row(id, label, value), do: %{id: id, label: label, value: value}

  defp add_rows(sections, section_id, rows) do
    rows = Enum.reject(rows, &(&1.value in [nil, ""]))
    Enum.map(sections, &if(&1.id == section_id, do: %{&1 | rows: &1.rows ++ rows}, else: &1))
  end

  defp names_ksef_number?(title, ksef_number), do: present(ksef_number) != nil and String.starts_with?(title, ksef_number)

  defp present(value) when value in [nil, ""], do: nil
  defp present(value), do: value

  defp amount_number(amount), do: amount |> Money.to_string!(currency_symbol: "") |> String.trim()

  # The copy button keeps the account as stored.
  defp group_account(account), do: account |> AccountNumber.groups() |> Enum.join(" ")

  # The counterparty has no logo in Firmowid, so its initials stand in: "Acme Sp. z o.o."
  # and "ACME SPÓŁKA Z OGRANICZONĄ ODPOWIEDZIALNOŚCIĄ" give "A", "Jan Kowalski" gives "JK".
  # Only the words before the legal form count ("SC Johnson" keeps its first word), without
  # quotes, and only capitalized ones; a name with none, such as "„acme” s.c.", shows its
  # first character.
  defp initials(name) do
    {first, rest} =
      name
      |> String.split(~r/[\s\-–]+/u, trim: true)
      |> Enum.map(&String.replace(&1, ~r/^\p{P}+/u, ""))
      |> Enum.split(1)

    words =
      first ++
        Enum.take_while(
          rest,
          &(not String.match?(&1, ~r/^(sp|spółka|s\.?a|s\.?c|s\.?k\.?a)\b/iu))
        )

    case words |> Enum.filter(&String.match?(&1, ~r/^\p{Lu}/u)) |> Enum.take(2) do
      [] -> String.upcase(String.first(Enum.join(words)) || String.first(name))
      capitalized -> Enum.map_join(capitalized, &String.first/1)
    end
  end
end
