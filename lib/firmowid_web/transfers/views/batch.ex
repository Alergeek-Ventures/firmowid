defmodule FirmowidWeb.Transfers.Views.Batch do
  @moduledoc """
  Prepares one file with many transfers to import into the bank: for chosen cost invoices, or for
  a month's payouts to employees. The list shows each transfer as it goes into the file, and those
  that cannot, with the reason. Downloading the file marks nothing as paid.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Inputs
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Alert
  import FirmowidWeb.DesignSystem.Components.Badge
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.EmptyState
  import FirmowidWeb.DesignSystem.Components.MonthPicker
  import FirmowidWeb.Invoicing.Components.SellerAccountWarning
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.BatchTransfer
  alias Firmowid.Finances.ElixirFile
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.LocalDate
  alias Firmowid.TimeFormatter
  alias Firmowid.Timetracker
  alias FirmowidWeb.Infrastructure.Hooks.RequireAdmin
  alias FirmowidWeb.Infrastructure.UserAuth
  alias FirmowidWeb.Invoicing.Utilities.BankBadges
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation
  alias FirmowidWeb.Management.Utilities.Navigation
  alias FirmowidWeb.Payroll.Components.MonthlyPayout
  alias FirmowidWeb.Transfers.Utilities.Batch
  alias FirmowidWeb.Transfers.Utilities.Navigation, as: TransfersNavigation
  alias Phoenix.LiveView.Socket

  # A company without a bank connection never settles an invoice here, so its old ones wait
  # behind a button instead of filling the list.
  @recent_days 60

  @impl true
  def mount(params, session, %{assigns: %{live_action: :payouts}} = socket) do
    case RequireAdmin.on_mount(:default, params, session, socket) do
      {:cont, socket} ->
        months = Timetracker.months_with_sessions(%{}, socket.assigns.ash_scope)

        {:ok,
         socket
         |> assign(:page_title, gettext("Transfer batch: payouts"))
         |> assign(:active_months, months)
         |> assign_batch()}

      {:halt, socket} ->
        {:ok, socket}
    end
  end

  def mount(_params, _session, %{assigns: %{current_user: user, current_org: org}} = socket) do
    if Ash.can?({CostInvoice, :list}, socket.assigns.ash_scope) do
      {:ok,
       socket
       |> assign(:page_title, gettext("Transfer batch: cost invoices"))
       |> assign_batch()}
    else
      {:ok, redirect(socket, to: UserAuth.signed_in_path_for_user(user, org.id))}
    end
  end

  defp assign_batch(socket) do
    accounts = Batch.paying_accounts(socket.assigns.ash_scope)

    socket
    |> assign(:no_padding, true)
    |> assign(:accounts, accounts)
    |> assign(:account, List.first(accounts))
    |> assign(:date, LocalDate.today())
    |> assign(:older?, false)
  end

  # Both pages are one LiveView, so a live patch reaches the payouts without a mount.
  @impl true
  def handle_params(
        _params,
        _uri,
        %{assigns: %{live_action: :payouts, current_user: %{member: %{role: role}} = user}} = socket
      )
      when role != :admin do
    {:noreply, redirect(socket, to: UserAuth.signed_in_path_for_user(user, socket.assigns.current_org.id))}
  end

  def handle_params(params, _uri, socket) do
    month = Navigation.parse_month(params)
    entries = Batch.entries(socket.assigns.live_action, month, socket.assigns.ash_scope)

    # Everyone is paid each month, while an invoice is paid when the company decides to.
    selected =
      case socket.assigns.live_action do
        :payouts -> for %{transfer: %{skip_reason: nil} = transfer} <- entries, do: transfer.id
        :cost_invoices -> []
      end

    {:noreply, assign(socket, month: month, entries: entries, selected: MapSet.new(selected))}
  end

  @impl true
  def handle_event("change", params, socket), do: {:noreply, assign_form(socket, params)}

  # The file pays what is on screen. The transfers and accounts are read again, and when the file or
  # a warning would differ, for example after a correction arrived, the list shows them instead.
  def handle_event("download", params, socket) do
    %{live_action: kind, month: month, ash_scope: scope} = socket.assigns
    before = assign_form(socket, params)
    shown = file(before)

    socket =
      socket
      |> assign(
        entries: Batch.entries(kind, month, scope),
        accounts: Batch.paying_accounts(scope)
      )
      |> assign_form(params)

    cond do
      shown == nil ->
        {:noreply, socket}

      file(socket) == shown and chosen(socket.assigns) == chosen(before.assigns) and
          params["data"] == Date.to_iso8601(socket.assigns.date) ->
        {:noreply,
         push_event(socket, "download-transfers", %{
           content: shown,
           filename: Batch.filename(kind, month)
         })}

      true ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext("The transfers changed in the meantime. Check the list and download the file again.")
         )}
    end
  end

  def handle_event("select_all", _params, socket) do
    ids = for entry <- payable(listed(socket.assigns)), do: entry.transfer.id
    {:noreply, assign(socket, :selected, MapSet.new(ids))}
  end

  def handle_event("select_none", _params, socket), do: {:noreply, assign(socket, :selected, MapSet.new())}

  def handle_event("show_older", _params, socket), do: {:noreply, assign(socket, :older?, true)}

  def handle_event("change-month", %{"month" => month}, socket) do
    {:noreply,
     push_patch(socket,
       to: TransfersNavigation.batch_path(:payouts, Navigation.parse_month(%{"miesiac" => month}))
     )}
  end

  defp assign_form(socket, params) do
    accounts = socket.assigns.accounts

    assign(socket,
      selected: MapSet.new(List.wrap(params["wybrane"])),
      account: Enum.find(accounts, List.first(accounts), &(&1.id == params["rachunek"])),
      date: Batch.transfer_date(params["data"], LocalDate.today())
    )
  end

  defp chosen(assigns), do: assigns.entries |> payable() |> Enum.filter(&(&1.transfer.id in assigns.selected))

  # Nil while there is nothing to pay or no account to pay from.
  defp file(%Socket{assigns: assigns}), do: file(assigns)

  defp file(assigns) do
    chosen = chosen(assigns)

    if chosen != [] and assigns.account != nil,
      do: Batch.file(chosen, assigns.account, assigns.current_org, assigns.date)
  end

  # What is chosen counts in the total, so it is never hidden: a lost connection or a changed due
  # date would otherwise leave it in the total but not on the list.
  defp listed(%{older?: true, entries: entries}), do: entries

  defp listed(%{entries: entries, selected: selected}),
    do: Enum.reject(entries, &(older?(&1) and &1.transfer.id not in selected))

  defp older?(%{due_on: due_on}), do: Date.diff(LocalDate.today(), due_on) > @recent_days
  defp older?(_payout), do: false

  defp payable(entries), do: Enum.filter(entries, &is_nil(&1.transfer.skip_reason))

  @impl true
  def render(assigns) do
    listed = listed(assigns)
    payable = payable(listed)
    chosen = chosen(assigns)

    file = file(assigns)

    assigns =
      assign(assigns,
        payable: payable,
        skipped: listed -- payable,
        chosen: chosen,
        older_count: length(assigns.entries) - length(listed),
        total: chosen |> Enum.map(& &1.transfer) |> BatchTransfer.total(),
        downloadable?: file != nil,
        too_large?: file != nil and ElixirFile.too_large?(file, assigns.account.iban)
      )

    ~H"""
    <div class="flex w-full flex-col gap-6 px-4 py-6 md:px-10 md:pt-8 md:pb-12">
      <header class="flex flex-col gap-4">
        <.back navigate={back_path(@live_action, @month)} class="self-start">
          {if @live_action == :payouts, do: pgettext("sidebar", "Team"), else: gettext("Invoices")}
        </.back>
        <div class="flex flex-wrap items-center gap-3">
          <h1 class="role-subpage-title">{@page_title}</h1>
          <.badge id="transfers-beta">BETA</.badge>
        </div>
      </header>

      <.alert id="transfers-beta-note" class="max-w-4xl">
        {gettext(
          "We are still testing this file with various banks. Import it into your bank and tell us how it went: name the bank and quote the message it showed if it refused the file."
        )}
        <:actions>
          <.button
            type="button"
            variant="outline"
            size="small"
            phx-click={show_modal("support-modal")}
          >
            {gettext("Tell us how it went")}
          </.button>
        </:actions>
      </.alert>

      <.form
        for={%{}}
        id="transfers-form"
        phx-change="change"
        phx-submit="download"
        phx-hook=".TransfersDownload"
        class="flex items-start gap-8 max-xl:flex-col max-xl:items-stretch"
      >
        <div class="flex min-w-0 flex-1 flex-col gap-6">
          <div class="flex flex-wrap items-center gap-3">
            <.month_picker
              :if={@live_action == :payouts}
              id="month"
              show_on_mobile
              selected_date={@month}
              active_months={@active_months}
            />
            <.button
              :if={@payable != []}
              id="transfers-select-all"
              type="button"
              variant="tertiary"
              phx-click={
                if(length(@chosen) == length(@payable), do: "select_none", else: "select_all")
              }
            >
              {if length(@chosen) == length(@payable),
                do: gettext("Clear selection"),
                else: gettext("Select all")}
            </.button>
          </div>

          <.empty_state
            :if={@entries == []}
            size="small"
            title={
              if @live_action == :payouts,
                do: gettext("No payouts for this month"),
                else: gettext("No unpaid cost invoices to transfer")
            }
          />

          <ul :if={@payable != []} id="transfers-payable" class="flex flex-col gap-2">
            <li :for={entry <- @payable} id={"transfer-#{entry.transfer.id}"}>
              <.payable_row
                entry={entry}
                selected?={entry.transfer.id in @selected}
              />
            </li>
          </ul>

          <.button
            :if={@older_count > 0}
            id="transfers-show-older"
            type="button"
            variant="outline"
            class="self-start"
            phx-click="show_older"
          >
            {ngettext(
              "Show %{count} invoice due earlier",
              "Show %{count} invoices due earlier",
              @older_count
            )}
          </.button>

          <section :if={@skipped != []} id="transfers-skipped" class="flex flex-col gap-3">
            <h2 class="role-section">{gettext("Not in the file")}</h2>
            <ul class="flex flex-col gap-2">
              <li
                :for={entry <- @skipped}
                class="flex flex-wrap items-baseline justify-between gap-x-6 gap-y-1 rounded-sm bg-white px-4 py-3"
              >
                <div class="flex min-w-0 flex-col">
                  <.source_link entry={entry} class="role-card-title-dense wrap-anywhere">
                    {entry.transfer.recipient || gettext("No name")}
                  </.source_link>
                  <span class="text-sm role-secondary wrap-anywhere">{entry.transfer.title}</span>
                  <.payment_notes entry={entry} />
                </div>
                <div class="flex flex-col items-end max-sm:items-start">
                  <span data-reason={entry.transfer.skip_reason} class="text-sm text-brick-800">
                    {skip_reason(entry.transfer.skip_reason)}
                  </span>
                  <span :if={entry.transfer.amount} class="role-amount text-grey-600">
                    {entry.transfer.amount}
                  </span>
                </div>
              </li>
            </ul>
          </section>
        </div>

        <aside class="sticky top-6 flex w-88 shrink-0 flex-col gap-5 rounded-sm bg-white p-5 max-xl:static max-xl:w-full">
          <dl class="flex flex-col gap-1">
            <dt class="role-label">
              {ngettext(
                "%{count} transfer, in total",
                "%{count} transfers, in total",
                length(@chosen)
              )}
            </dt>
            <dd id="transfers-total" class="role-figure-main text-grey-900">{@total}</dd>
          </dl>

          <%= if @accounts == [] do %>
            <p id="transfers-no-account" class="role-body">
              {gettext(
                "Add your company's PLN account first: the file says which account to pay from."
              )}
              <.link
                :if={@current_user.member.role == :admin}
                kind="text"
                navigate={~p"/ustawienia/bank/dodaj"}
              >
                {gettext("Add bank account")}
              </.link>
            </p>
          <% else %>
            <.input
              type="select"
              id="transfers-account"
              name="rachunek"
              label={gettext("Pay from the account")}
              options={Enum.map(@accounts, &{account_label(&1), &1.id})}
              value={@account.id}
            />
            <.input
              type="date"
              id="transfers-date"
              name="data"
              label={gettext("Transfer date")}
              value={@date}
              min={LocalDate.today()}
              required
            />
            <p id="transfers-bank-note" class="role-body">
              {bank_note(@account)}
              {gettext(
                "Banks accept few characters, so the file has l instead of ł and leaves out signs such as & and quotation marks."
              )}
            </p>
            <p :if={@too_large?} id="transfers-too-large" class="role-body text-brick-800">
              {gettext(
                "mBank takes up to 50 transfers and 10 kB in one file. Select fewer and download several files."
              )}
            </p>
          <% end %>

          <p
            :if={Enum.any?(@chosen, & &1[:unverified?])}
            id="transfers-verify"
            class="role-body text-grey-900"
          >
            {gettext(
              "We are not certain of the data of some of these invoices. Compare the account and amount with the document, and check that it does not require split payment."
            )}
          </p>

          <.button
            id="transfers-download"
            type="submit"
            variant="special"
            disabled={not @downloadable?}
            class="w-full"
          >
            <Lucideicons.file_down class="size-5" aria-hidden="true" />
            {gettext("Download the file")}
          </.button>
          <p class="text-sm role-secondary">
            {if @live_action == :payouts,
              do:
                gettext(
                  "Downloading does not mark the payouts as paid. They count as paid once the transfer appears on your account, so do not import the same file twice."
                ),
              else:
                gettext(
                  "Downloading does not mark the invoices as paid. They count as paid once the transfer appears on your account, so do not import the same file twice."
                )}
          </p>
        </aside>
      </.form>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".TransfersDownload">
        export default {
          mounted() {
            this.handleEvent("download-transfers", ({ content, filename }) => {
              // As text, a browser may add ".txt" after ".pli", which the banks look for.
              const blob = new Blob([content], { type: "application/octet-stream" });
              const url = URL.createObjectURL(blob);
              const link = document.createElement("a");
              link.href = url;
              link.download = filename;
              link.click();
              // Safari starts the download after the click returns.
              setTimeout(() => URL.revokeObjectURL(url), 10000);
            });
          },
        };
      </script>
    </div>
    """
  end

  attr :entry, :map, required: true
  attr :selected?, :boolean, required: true

  defp payable_row(assigns) do
    ~H"""
    <div class="flex flex-col gap-3 rounded-sm bg-white px-4 py-3">
      <div class="flex items-start gap-4">
        <input
          type="checkbox"
          id={"transfer-choice-#{@entry.transfer.id}"}
          name="wybrane[]"
          value={@entry.transfer.id}
          checked={@selected?}
          aria-label={
            gettext("Transfer to %{recipient}: %{title}",
              recipient: @entry.transfer.recipient,
              title: @entry.transfer.title
            )
          }
          class="mt-1 size-4 shrink-0 cursor-pointer rounded-sm border border-grey-700 text-grey-700 focus:ring-0 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-(--focus-ring)"
        />
        <div class="grid min-w-0 flex-1 grid-cols-[minmax(0,1.2fr)_minmax(0,1fr)_8rem] gap-x-6 gap-y-1 max-md:grid-cols-[minmax(0,1fr)_auto]">
          <div class="flex min-w-0 flex-col">
            <span class="flex flex-wrap items-center gap-2">
              <.source_link entry={@entry} class="role-card-title-dense wrap-anywhere">
                {@entry.transfer.recipient}
              </.source_link>
              <.badge :if={@entry[:account_change]} tone="danger">{badge_label()}</.badge>
            </span>
            <span class="text-sm text-grey-700 tabular-nums">
              {@entry.transfer.account |> AccountNumber.groups() |> Enum.join(" ")}
            </span>
          </div>
          <div class="flex min-w-0 flex-col text-sm max-md:order-last max-md:col-span-full">
            <span class="wrap-anywhere text-grey-900">{@entry.transfer.title}</span>
            <span :if={@entry[:due_on]} class="role-secondary">
              {gettext("due %{date}", date: TimeFormatter.format_date(@entry.due_on))}
            </span>
            <.payment_notes entry={@entry} />
          </div>
          <span class="text-end role-amount text-nowrap text-grey-900">{@entry.transfer.amount}</span>
        </div>
      </div>
      <.seller_account_warning
        :if={@selected? and @entry[:account_change]}
        id={"transfer-account-warning-#{@entry.transfer.id}"}
        change={@entry.account_change}
        read_from_document?={@entry.read_from_document?}
      />
    </div>
    """
  end

  attr :entry, :map, required: true

  # Also outside the file, where the invoice may have to be paid by hand.
  defp payment_notes(assigns) do
    ~H"""
    <span :if={@entry[:partly_paid?]} data-note="partly-paid" class="text-sm role-secondary">
      {gettext("A part was paid before the invoice was issued. This is the rest.")}
    </span>
    <span :if={@entry[:account_is_factors?]} data-note="factor" class="text-sm role-secondary">
      {gettext("The account belongs to a factoring company, not to the seller.")}
    </span>
    """
  end

  attr :entry, :map, required: true
  attr :class, :any, default: nil
  slot :inner_block, required: true

  # The invoice or the employee behind the transfer, where what is missing can be filled in.
  defp source_link(assigns) do
    ~H"""
    <.link kind="unstyled" navigate={source_path(@entry)} class={["hover:underline", @class]}>
      {render_slot(@inner_block)}
    </.link>
    """
  end

  defp source_path(%{member_id: member_id}), do: Navigation.employee_path(member_id, %{})

  defp source_path(%{transfer: %{id: invoice_id}}), do: InvoicingNavigation.cost_invoice_show_path(invoice_id)

  defp back_path(:payouts, month), do: Navigation.employees_path(:index, %{miesiac: month})
  defp back_path(:cost_invoices, _month), do: InvoicingNavigation.invoices_list_path()

  defp account_label(account) do
    digits = AccountNumber.key(account.iban)
    bank = BankBadges.bank_for_account(account.iban)

    "#{account.name || (bank && bank.name) || account.institution_name} ···· #{String.slice(digits, -4, 4)}"
  end

  # Only a bank whose instructions describe this format is named as accepting it.
  defp bank_note(account) do
    case ElixirFile.documented_system(account.iban) do
      nil ->
        gettext(
          "We have not confirmed that this bank imports this format (Elixir-O). Look for it among the formats when you import transfers."
        )

      system ->
        gettext(
          "%{bank} describes this format (Elixir-O) in its instructions for importing transfers.",
          bank: system
        )
    end
  end

  defp skip_reason(:split_payment), do: gettext("Requires split payment, pay it in your bank")
  defp skip_reason(:repeated), do: gettext("Another copy of the same invoice")
  defp skip_reason(:other_copy_paid), do: gettext("Another copy of this invoice is already paid")
  defp skip_reason(:already_paid), do: gettext("Already paid")
  defp skip_reason(:payout_incomplete), do: MonthlyPayout.status_label(nil)
  defp skip_reason(:payout_unsupported), do: MonthlyPayout.status_label(%{status: :unsupported})
  defp skip_reason(:no_recipient), do: gettext("No recipient name")
  defp skip_reason(:foreign_currency), do: gettext("Currency other than PLN")
  defp skip_reason(:invalid_amount), do: gettext("Amount that cannot be transferred")
  defp skip_reason(:tax_account), do: gettext("Taxes and ZUS need a different kind of transfer")
  defp skip_reason(:no_account), do: gettext("No account number")
  defp skip_reason(:foreign_account), do: gettext("Foreign account")
  defp skip_reason(:invalid_account), do: gettext("Invalid account number")
end
