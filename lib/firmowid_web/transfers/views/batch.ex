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
  import FirmowidWeb.DesignSystem.Components.Notice
  import FirmowidWeb.Invoicing.Components.SellerAccountWarning
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.BankDataGap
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
  alias FirmowidWeb.Transfers.Utilities.Batch
  alias FirmowidWeb.Transfers.Utilities.Navigation, as: TransfersNavigation
  alias Phoenix.LiveView.Socket

  # A company without a bank connection never settles an invoice here, so its old ones wait
  # behind a link instead of filling the list, unless there is nothing else to pay.
  @recent_days 60

  # What the company can fix in Firmowid for a payout, and what it has to pay by itself in the
  # bank. An invoice's account number, recipient and amount cannot be changed in Firmowid, so
  # those are paid in the bank too. Every other reason goes to the last section, so no transfer
  # drops off the page.
  @to_complete [
    :no_account,
    :invalid_account,
    :no_recipient,
    :invalid_amount,
    :payout_incomplete,
    :payout_unsupported
  ]
  # Of those, the ones to look at; the rest miss details to fill in.
  @to_check [:invalid_amount, :payout_unsupported]
  @pay_in_bank [
    :no_account,
    :invalid_account,
    :no_recipient,
    :invalid_amount,
    :split_payment,
    :foreign_currency,
    :foreign_account,
    :tax_account
  ]

  # The quiet text button beside a heading or under a list.
  @quiet_button "cursor-pointer text-sm font-medium whitespace-nowrap text-grey-700 transition-colors duration-100 hover:text-grey-900 active:text-rust-700"

  # On phones a control takes touch on 44px while it looks the same: an invisible layer grows past
  # it. Each use says how far, towards the side with no text or other control.
  @touch "max-md:relative max-md:after:absolute max-md:after:inset-x-0 max-md:after:content-['']"
  # A 20px link or button with free room only above it.
  @touch_up "#{@touch} max-md:after:-top-6 max-md:after:bottom-0 max-md:after:min-w-11"
  # A 30px button with a border (the layer starts inside it), or the 36px download.
  @touch_button "#{@touch} max-md:after:-inset-y-2"

  @impl true
  def mount(params, session, %{assigns: %{live_action: :payouts}} = socket) do
    case RequireAdmin.on_mount(:default, params, session, socket) do
      {:cont, socket} ->
        {:ok,
         socket
         |> assign(:page_title, gettext("Transfer batch: payouts"))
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

  # The months of the payouts' picker.
  defp assign_active_months(%{assigns: %{live_action: :payouts, ash_scope: scope}} = socket),
    do: assign_new(socket, :active_months, fn -> Timetracker.months_with_sessions(%{}, scope) end)

  defp assign_active_months(socket), do: socket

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
    socket = assign_active_months(socket)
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
    ids = for entry <- selectable(payable(listed(socket.assigns))), do: entry.transfer.id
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

  # Nil while there is nothing to pay, no account to pay from, or more than its bank takes in a file.
  defp file(%Socket{assigns: assigns}), do: file(assigns)

  defp file(assigns) do
    file = encoded(assigns)
    if file && !exceeded_limit(file, assigns), do: file
  end

  defp encoded(assigns) do
    chosen = chosen(assigns)

    if chosen != [] and assigns.account != nil,
      do: Batch.file(chosen, assigns.account, assigns.current_org, assigns.date)
  end

  defp exceeded_limit(file, assigns), do: ElixirFile.exceeded_limit(file, assigns.account.iban)

  # What is chosen counts in the total, so it is never hidden: a lost connection or a changed due
  # date would otherwise leave it in the total but not on the list.
  defp listed(%{older?: true, entries: entries}), do: entries

  defp listed(%{entries: entries, selected: selected}) do
    if nothing_recent_to_pay?(entries),
      do: entries,
      else: Enum.reject(entries, &(older?(&1) and &1.transfer.id not in selected))
  end

  # Nothing recent is on the page at all, or only rows that the file cannot pay.
  defp nothing_recent_to_pay?(entries) do
    payable = payable(entries)
    Enum.all?(entries, &older?/1) or (payable != [] and Enum.all?(payable, &older?/1))
  end

  defp older?(%{due_on: due_on}), do: Date.diff(LocalDate.today(), due_on) > @recent_days
  defp older?(_payout), do: false

  defp payable(entries), do: Enum.filter(entries, &is_nil(&1.transfer.skip_reason))

  # A changed account of the seller is chosen only by hand, one by one.
  defp selectable(payable), do: Enum.reject(payable, & &1[:account_change])

  defp sections(skipped) do
    by_section = Enum.group_by(skipped, &section/1)

    for {section, title} <- [
          to_complete: gettext("To be completed"),
          pay_in_bank: gettext("To be paid in the bank"),
          left_out: gettext("Left out")
        ],
        entries = by_section[section] do
      {section, title, entries}
    end
  end

  defp to_fill_in?(reason), do: reason in @to_complete and reason not in @to_check

  defp section(%{member_id: _, transfer: %{skip_reason: reason}}) when reason in @to_complete, do: :to_complete

  defp section(%{transfer: %{skip_reason: reason}}) when reason in @pay_in_bank, do: :pay_in_bank
  defp section(_entry), do: :left_out

  @impl true
  def render(assigns) do
    listed = listed(assigns)
    payable = payable(listed)
    chosen = chosen(assigns)

    encoded = encoded(assigns)
    limit = encoded && exceeded_limit(encoded, assigns)

    assigns =
      assign(assigns,
        payable: payable,
        selectable?: selectable(payable) != [],
        sections: sections(listed -- payable),
        explain_completion?:
          payable(assigns.entries) == [] and
            Enum.any?(listed, &to_fill_in?(&1.transfer.skip_reason)),
        chosen: chosen,
        quiet_button: @quiet_button,
        touch: @touch,
        touch_up: @touch_up,
        touch_button: @touch_button,
        older_count: length(assigns.entries) - length(listed),
        total: chosen |> Enum.map(& &1.transfer) |> BatchTransfer.total(),
        downloadable?: encoded != nil and limit == nil,
        limit_message: limit && limit_message(limit, length(chosen))
      )

    ~H"""
    <%!-- From 1024px the month stands beside the title, below that under the notice. --%>
    <div class="grid w-full grid-cols-[minmax(0,1fr)] content-start gap-6 px-4 py-6 md:px-10 md:pt-8 md:pb-12 lg:grid-cols-[minmax(0,1fr)_auto]">
      <header class="flex flex-col gap-1 lg:col-start-1 lg:row-start-1">
        <.back navigate={back_path(@live_action, @month)} variant="quiet" class="self-start">
          {if @live_action == :payouts, do: pgettext("sidebar", "Team"), else: gettext("Invoices")}
        </.back>
        <div class="flex flex-wrap items-center gap-3">
          <h1 class="role-subpage-title">{gettext("Transfer batch")}</h1>
          <.badge id="transfers-beta">BETA</.badge>
        </div>
      </header>

      <.month_picker
        :if={@live_action == :payouts}
        id="month"
        show_on_mobile
        selected_date={@month}
        active_months={@active_months}
        class="max-lg:row-start-4 max-lg:w-full lg:col-start-2 lg:row-start-1 lg:self-end"
      />

      <p id="transfers-explanation" class="-mt-3 max-w-160 text-sm text-grey-700 lg:col-span-full">
        {gettext(
          "Download one file with all the transfers and upload it to your bank. The transfers fill in by themselves, and the bank sends them only after you confirm."
        )}
      </p>

      <.alert id="transfers-beta-note" placement="end" class="lg:col-span-full">
        {gettext(
          "We are testing this file with various banks. Let us know whether yours accepted it."
        )}
        <:actions>
          <.button
            type="button"
            variant="outline"
            size="small"
            class={@touch_button}
            phx-click={JS.push_focus() |> show_modal("transfer-feedback-modal")}
          >
            {gettext("Tell us how it went")}
          </.button>
        </:actions>
      </.alert>

      <%!-- Below 1280px the panel stands between the list and the other sections. --%>
      <.form
        for={%{}}
        id="transfers-form"
        phx-change="change"
        phx-submit="download"
        phx-hook=".TransfersDownload"
        class={[
          "grid grid-cols-[minmax(0,1fr)] gap-6 lg:col-span-full",
          @payable != [] && "xl:grid-cols-[minmax(0,1fr)_22rem] xl:grid-rows-[auto_1fr] xl:gap-x-8"
        ]}
      >
        <div
          :if={@entries == [] or @payable != [] or @older_count > 0}
          class="@container flex min-w-0 flex-col gap-2 xl:col-start-1"
        >
          <.empty_state
            :if={@entries == []}
            size="small"
            title={
              if @live_action == :payouts,
                do: gettext("No payouts for this month"),
                else: gettext("No cost invoices to pay")
            }
            class="gap-4! py-16!"
          >
            <:icon>
              <.figma_icon
                name={if @live_action == :payouts, do: "zespol", else: "faktury"}
                class="text-grey-400"
              />
            </:icon>
            <p class="text-sm role-secondary">
              {if @live_action == :payouts,
                do: gettext("People with a salary set will appear here."),
                else: gettext("Unpaid invoices with payment by bank transfer will appear here.")}
              <%!-- The touch area grows up only as far as the sentence above. --%>
              <.link
                kind="unstyled"
                navigate={
                  if @live_action == :payouts,
                    do: back_path(@live_action, @month),
                    else:
                      InvoicingNavigation.invoicing_index_path(%{
                        month: LocalDate.today(),
                        filter: :invoices,
                        subfilter: :zakupowe
                      })
                }
                class={[
                  "mt-2 block text-xs font-medium text-grey-600 underline hover:text-grey-700 max-md:after:-top-2 max-md:after:-bottom-5",
                  @touch
                ]}
              >
                {if @live_action == :payouts,
                  do: gettext("Go to the team"),
                  else: gettext("See cost invoices")}
              </.link>
            </p>
          </.empty_state>

          <%= if @payable != [] do %>
            <div class="flex items-baseline gap-3 pb-1">
              <h2 class="role-section">{gettext("To transfer")}</h2>
              <span id="transfers-count" class="text-sm role-secondary">
                {pgettext("transfer batch", "%{selected} of %{total}",
                  selected: length(@chosen),
                  total: length(@payable)
                )}
              </span>
              <.button
                :if={@chosen != [] or @selectable?}
                id="transfers-select-all"
                type="button"
                variant="unstyled"
                class={["ml-auto", @quiet_button, @touch_up]}
                phx-click={if(@chosen == [], do: "select_all", else: "select_none")}
              >
                {if @chosen == [], do: gettext("Select all"), else: gettext("Clear selection")}
              </.button>
            </div>
            <ul id="transfers-payable" class="flex flex-col gap-2">
              <li :for={entry <- @payable} id={"transfer-#{entry.transfer.id}"}>
                <.payable_row entry={entry} selected?={entry.transfer.id in @selected} />
              </li>
            </ul>
          <% end %>

          <.button
            :if={@older_count > 0}
            id="transfers-show-older"
            type="button"
            variant="unstyled"
            class={
              [
                "-mb-3 self-start py-3 md:-mb-0.5 md:py-0.5",
                # 12px under the last row, while the touch target grows around the text.
                if(@payable != [], do: "-mt-2 md:mt-0.5", else: "-mt-3 md:-mt-0.5"),
                @quiet_button
              ]
            }
            phx-click="show_older"
          >
            {ngettext("Show %{count} older invoice", "Show %{count} older invoices", @older_count)}
          </.button>
        </div>

        <aside
          :if={@payable != []}
          id="transfers-panel"
          class="flex flex-col gap-4 self-start rounded-sm bg-white p-6 max-xl:self-stretch xl:sticky xl:top-6 xl:col-start-2 xl:row-span-2 xl:row-start-1"
        >
          <dl class="flex justify-between gap-1">
            <dt class="role-label">
              {ngettext("%{count} transfer", "%{count} transfers", length(@chosen))}
            </dt>
            <dd id="transfers-total" class="role-figure-main text-grey-900">{@total}</dd>
          </dl>

          <%= if @accounts == [] do %>
            <p id="transfers-no-account" class="role-body">
              {gettext("Before you download the transfer batch, add your company's account in złoty.")}
              <.link
                :if={@current_user.member.role == :admin}
                kind="text"
                size="small"
                navigate={~p"/ustawienia/bank/dodaj"}
              >
                {pgettext("transfer batch", "Add account")}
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
              input_class="figma-date-icon"
              label={gettext("Transfer date")}
              value={@date}
              min={LocalDate.today()}
              required
            />
          <% end %>

          <p
            :if={Enum.any?(@chosen, & &1[:unverified?])}
            id="transfers-verify"
            class="role-body text-grey-900"
          >
            {gettext(
              "We read some of the data from documents. Compare the account and amount with the invoice, and check that it does not require split payment."
            )}
          </p>

          <div class="flex flex-col">
            <%!-- The live region is always there, so that the reason is announced when it appears. --%>
            <div role="status">
              <div :if={@limit_message} class="mb-4">
                <.notice id="transfers-too-large" kind={:error} body={@limit_message} />
              </div>
            </div>
            <.button
              id="transfers-download"
              type="submit"
              variant="special"
              disabled={not @downloadable?}
              aria-describedby={@limit_message && "transfers-too-large"}
              class={["w-full", @touch_button]}
            >
              <.figma_icon name="download" class="size-5" />
              {gettext("Download the file")}
            </.button>
          </div>
          <p :if={@accounts != []} id="transfers-closing-note" class="text-sm role-secondary">
            {closing_note(@live_action, @account)}
          </p>
        </aside>

        <div :if={@sections != []} class="@container flex min-w-0 flex-col gap-6 xl:col-start-1">
          <section
            :for={{section, title, entries} <- @sections}
            id={"transfers-#{section |> Atom.to_string() |> String.replace("_", "-")}"}
            class="flex flex-col gap-3"
          >
            <div class="flex flex-col gap-1">
              <h2 class="role-section">{title}</h2>
              <p
                :if={section == :to_complete and @explain_completion?}
                id="transfers-to-complete-explanation"
                class="text-sm text-grey-700"
              >
                {gettext(
                  "These payouts cannot be added to the transfer batch yet. Fill in the missing details first."
                )}
              </p>
            </div>
            <ul class="flex flex-col gap-2">
              <.outside_row
                :for={entry <- entries}
                entry={entry}
                month={@month}
                fixable?={section == :to_complete}
              />
            </ul>
          </section>
        </div>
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
    <%!-- The feedback window of this page: the support form, asking about the bank. --%>
    <.live_component
      module={FirmowidWeb.Support.Components.Form}
      id="transfer-feedback"
      variant={:transfer}
      bank={bank_name(@account)}
      current_user={@current_user}
      scope={@ash_scope}
      current_uri={@current_uri}
      live_action={@live_action}
    />
    """
  end

  attr :entry, :map, required: true
  attr :selected?, :boolean, required: true

  defp payable_row(assigns) do
    assigns = assign(assigns, :touch_up, @touch_up)

    ~H"""
    <div class="flex flex-col gap-3 rounded-sm bg-white px-4 py-3">
      <div class="flex items-start gap-4">
        <%!-- On phones the label takes touch around the 16px box without moving it. --%>
        <label class="flex shrink-0 cursor-pointer max-md:-m-3.5 max-md:p-3.5">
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
        </label>
        <%!-- Columns only where the account number has its own line. --%>
        <div class="grid min-w-0 flex-1 grid-cols-[minmax(0,1fr)_auto] gap-x-6 gap-y-1 @[40rem]:grid-cols-[minmax(16.5rem,1.2fr)_minmax(0,1fr)_8rem]">
          <div class="flex min-w-0 flex-col">
            <.source_link
              entry={@entry}
              title={@entry.transfer.recipient}
              class={["max-w-full self-start role-card-title-dense wrap-anywhere", @touch_up]}
            >
              <%!-- Cut off inside the link, or it would cut the link's touch area too. --%>
              <span class="block @[40rem]:truncate">{@entry.transfer.recipient}</span>
            </.source_link>
            <span class={[
              "text-sm tabular-nums",
              if(@entry[:account_change], do: "font-medium text-brick-700", else: "text-grey-700")
            ]}>
              {@entry.transfer.account |> AccountNumber.groups() |> Enum.join(" ")}
            </span>
          </div>
          <div class="flex min-w-0 flex-col text-sm @max-[40rem]:order-last @max-[40rem]:col-span-full">
            <span class="wrap-anywhere text-grey-900">{@entry.transfer.title}</span>
            <span :if={@entry[:due_on]} class="role-secondary">
              {gettext("due %{date}", date: TimeFormatter.format_date(@entry.due_on))}
            </span>
            <.payment_notes entry={@entry} />
          </div>
          <div class="text-end">
            <div class="role-amount text-nowrap text-grey-900">{@entry.transfer.amount}</div>
            <div
              :if={@entry[:account_change]}
              data-note="changed-account"
              class="flex items-center justify-end gap-1 text-sm font-semibold whitespace-nowrap text-brick-700"
            >
              <.figma_icon name="alert_triangle" class="size-4 shrink-0" />
              {badge_label()}
            </div>
          </div>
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
  attr :fixable?, :boolean, required: true
  attr :month, Date, required: true

  # A transfer that stays out of the file. One markup for both layouts: in a narrow list the reason
  # stands over the amount, or goes under the name where there is a button to fix it; in a wide one
  # they are columns.
  defp outside_row(assigns) do
    # A left out transfer is not to be paid, so its row is just what it is, why and how much.
    action = assigns.fixable? && fix_action(assigns.entry)

    assigns =
      assign(assigns,
        touch_up: @touch_up,
        touch_button: @touch_button,
        amount: assigns.entry.transfer.amount,
        left_out?: section(assigns.entry) == :left_out,
        missing: missing_details(assigns.entry),
        action: action,
        path:
          if(action,
            do: fix_path(action, assigns.entry, assigns.month),
            else: source_path(assigns.entry)
          )
      )

    ~H"""
    <li class={
      [
        "grid min-h-14 grid-cols-[minmax(0,1fr)_auto] content-center items-center gap-x-3 rounded-sm bg-white px-4 py-3 text-sm @xl:grid-cols-[minmax(0,1fr)_auto_9rem] @xl:grid-rows-[1fr_auto_auto_1fr] @xl:gap-x-6 @xl:gap-y-0",
        @amount && @fixable? && "gap-y-2",
        # The amount stays right under the reason, however many lines the name takes.
        @amount && !@fixable? && "@max-xl:grid-rows-[auto_1fr]"
      ]
    }>
      <div class={[
        "col-start-1 row-start-1 flex min-w-0 flex-col self-start @xl:row-span-4 @xl:self-center",
        !@fixable? && @amount && "row-span-2"
      ]}>
        <.source_link
          entry={@entry}
          to={@path}
          class={["self-start role-card-title-dense wrap-anywhere", @touch_up]}
        >
          {@entry.transfer.recipient || gettext("No name")}
        </.source_link>
        <%!-- A payout's title only repeats the month chosen above. --%>
        <span :if={!@entry[:member_id]} class="role-secondary wrap-anywhere">
          {@entry.transfer.title}
        </span>
        <.payment_notes :if={!@left_out?} entry={@entry} />
      </div>
      <span
        data-reason={@entry.transfer.skip_reason}
        data-missing={@missing != [] && length(@missing)}
        data-at-least={at_least?(@missing)}
        class={
          [
            "relative",
            # A long name takes a second line rather than the room of the name beside it.
            length(@missing) == 1 && "@xl:max-w-80 @xl:text-balance",
            if(!@fixable? && @amount,
              do: "col-start-2 row-start-1 self-start text-end @xl:self-center",
              else: "col-start-1 row-start-2 @xl:col-start-2 @xl:text-end"
            ),
            if(@fixable?, do: "text-brick-800", else: "text-grey-700"),
            if(@amount, do: "@xl:row-start-2", else: "@xl:row-span-4 @xl:row-start-1"),
            !@fixable? && "@xl:col-end-4"
          ]
        }
      >
        <.payout_reason entry={@entry} missing={@missing} />
      </span>
      <span
        :if={@amount}
        class={[
          "col-start-2 self-start text-end role-amount text-nowrap text-grey-900 @xl:row-start-3",
          if(@fixable?, do: "row-start-1", else: "row-start-2"),
          !@fixable? && "@xl:col-end-4"
        ]}
      >
        {@amount}
      </span>
      <.link
        :if={@fixable?}
        kind="button"
        variant="outline"
        size="small"
        navigate={@path}
        aria-label={action_label(@action, @entry)}
        class={[
          "col-start-2 w-36 justify-self-end @xl:col-start-3 @xl:row-span-4 @xl:row-start-1",
          if(@amount, do: "row-start-2", else: "row-span-2 row-start-1"),
          @touch_button
        ]}
      >
        {action_text(@action)}
      </.link>
    </li>
    """
  end

  attr :entry, :map, required: true

  # Also outside the file, where the invoice may have to be paid by hand.
  defp payment_notes(assigns) do
    ~H"""
    <span :if={@entry[:partly_paid?]} data-note="partly-paid" class="text-sm role-secondary">
      {gettext("The rest after a partial payment")}
    </span>
    <span :if={@entry[:account_is_factors?]} data-note="factor" class="text-sm role-secondary">
      {gettext("A factoring company's account")}
    </span>
    """
  end

  attr :entry, :map, required: true
  attr :to, :string, default: nil
  attr :class, :any, default: nil
  attr :rest, :global
  slot :inner_block, required: true

  # The invoice or the employee behind the transfer, where what is missing can be filled in.
  defp source_link(assigns) do
    ~H"""
    <.link
      kind="unstyled"
      navigate={@to || source_path(@entry)}
      class={["hover:underline", @class]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </.link>
    """
  end

  defp source_path(%{member_id: member_id}), do: Navigation.employee_path(member_id, %{})

  defp source_path(%{transfer: %{id: invoice_id}}), do: InvoicingNavigation.cost_invoice_show_path(invoice_id)

  # Where the button of a payout leads. A payout that needs checking has its reasons in the
  # month's summary on the first tab; the month also follows to the other tabs.
  defp fix_path(:check, %{member_id: member_id}, month), do: Navigation.employee_path(member_id, %{miesiac: month})

  defp fix_path(:add_document, %{member_id: member_id}, month),
    do: Navigation.employee_action_path(:documents, member_id, %{miesiac: month})

  defp fix_path(_on_profile, %{member_id: member_id}, month),
    do: Navigation.employee_action_path(:profile, member_id, %{miesiac: month})

  defp back_path(:payouts, month), do: Navigation.employees_path(:index, %{miesiac: month})
  defp back_path(:cost_invoices, _month), do: InvoicingNavigation.invoices_list_path()

  # The bank the transfer window asks about.
  defp bank_name(nil), do: nil

  defp bank_name(account) do
    case BankBadges.bank_for_account(account.iban) do
      %{name: name} -> name
      nil -> nil
    end
  end

  defp account_label(account) do
    digits = AccountNumber.key(account.iban)
    bank = BankBadges.bank_for_account(account.iban)

    "#{account.name || (bank && bank.name) || account.institution_name} ···· #{String.slice(digits, -4, 4)}"
  end

  # Why the chosen transfers do not fit in one file of the bank. Only mBank has limits.
  defp limit_message({:transfers, limit}, count) do
    ngettext(
      "%{count} transfer is selected, and %{bank} takes up to %{limit} in one file.",
      "%{count} transfers are selected, and %{bank} takes up to %{limit} in one file.",
      count,
      bank: "mBank",
      limit: limit
    )
  end

  defp limit_message(:size, _count) do
    gettext(
      "The file is too large, because %{bank} takes up to 10 kB. Clear some of the transfers.",
      bank: "mBank"
    )
  end

  # Only a connected account gets the transfers that mark what they paid.
  defp closing_note(kind, account) do
    cond do
      not BankDataGap.connected?(account) ->
        gettext("Do not import the same file twice.")

      kind == :payouts ->
        gettext(
          "Do not import the same file twice. We will mark the payouts as paid when the transfers appear on your account."
        )

      true ->
        gettext(
          "Do not import the same file twice. We will mark the invoices as paid when the transfers appear on your account."
        )
    end
  end

  # Facts whose value decides which others PayoutCalculation asks for, so a count with one of
  # them missing is only the least that is left.
  @reveals_more [
    :contract_type,
    :applicable_declaration,
    :payout_date,
    :tax_mode,
    :ppk,
    :youth_relief,
    :student,
    :student_until,
    :other_employment,
    :birthday,
    :employer_ppk_income
  ]

  defp at_least?(missing), do: Enum.any?(missing, &(&1 in @reveals_more))

  # What is in the way, one message: a single gap by name, more by number, with the names in
  # a tooltip (on touch the employee page behind the button lists them).
  attr :entry, :map, required: true
  attr :missing, :list, required: true

  defp payout_reason(%{missing: []} = assigns) do
    ~H"{skip_reason(@entry.transfer.skip_reason)}"
  end

  defp payout_reason(%{missing: [name]} = assigns) do
    assigns = assign(assigns, :name, name)

    ~H"""
    {gettext("Missing: %{details}", details: missing_name(@name))}
    """
  end

  defp payout_reason(assigns) do
    assigns =
      assign(assigns, :names, Enum.map(assigns.missing, &(&1 |> missing_name() |> capitalise())))

    ~H"""
    <.tooltip id={"missing-#{@entry.member_id}"} text={Enum.join(@names, "\n")} hide_on_click={false}>
      <span
        tabindex="0"
        aria-describedby={"missing-#{@entry.member_id}-list"}
        class="rounded-xs decoration-brick-300 decoration-1 underline-offset-4 transition-colors duration-100 ease-out hover:decoration-brick-800 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-(--focus-ring) max-md:relative max-md:inline-block max-md:after:absolute max-md:after:inset-x-0 max-md:after:content-[''] @max-xl:max-md:after:top-0 @max-xl:max-md:after:-bottom-2 @xl:max-md:after:-top-2 @xl:max-md:after:bottom-0 pointer-fine:underline"
      >
        {missing_count(@missing)}
      </span>
    </.tooltip>
    <span id={"missing-#{@entry.member_id}-list"} class="sr-only">{Enum.join(@names, ", ")}</span>
    """
  end

  defp missing_count(missing) do
    if at_least?(missing),
      do:
        ngettext(
          "At least %{count} detail missing",
          "At least %{count} details missing",
          length(missing)
        ),
      else: ngettext("%{count} detail missing", "%{count} details missing", length(missing))
  end

  # Only the first letter, so that "PIT-2" or "50%" stay as they are.
  defp capitalise(name) do
    {first, rest} = String.next_grapheme(name)
    String.upcase(first) <> rest
  end

  # What a payout still needs, each thing to fill in once: the calculation's gaps, and those of
  # the transfer, which its single skip reason hides.
  defp missing_details(%{transfer: %{skip_reason: :payout_incomplete} = transfer, missing: [_ | _] = missing}) do
    missing =
      if :hours_record in missing,
        do: Enum.map(missing -- [:gross], &if(&1 == :hours_record, do: :hours_or_gross, else: &1)),
        else: missing

    Enum.uniq(
      missing ++
        if(is_nil(transfer.account), do: [:account], else: []) ++
        if(BatchTransfer.text(transfer.recipient) == "", do: [:recipient], else: [])
    )
  end

  defp missing_details(_entry), do: []

  defp missing_name(:contract_type), do: pgettext("missing detail", "contract type")
  defp missing_name(:payout_date), do: pgettext("missing detail", "payout date")
  defp missing_name(:payout_date_basis), do: pgettext("missing detail", "planned or actual date")
  defp missing_name(:gross), do: pgettext("missing detail", "gross pay")
  defp missing_name(:hours_or_gross), do: pgettext("missing detail", "hours or gross pay")
  defp missing_name(:employment_active), do: pgettext("missing detail", "active contract")

  defp missing_name(:single_payment), do: pgettext("missing detail", "number of payouts this month")

  defp missing_name(:standard_pay), do: pgettext("missing detail", "benefits and deductions")

  defp missing_name(:insurance_unchanged), do: pgettext("missing detail", "insurance during the work period")

  defp missing_name(:birthday), do: pgettext("missing detail", "date of birth")

  defp missing_name(:applicable_declaration), do: pgettext("missing detail", "employee declarations")

  defp missing_name(:received_on), do: pgettext("missing detail", "declaration receipt date")
  defp missing_name(:applies_from), do: pgettext("missing detail", "declaration start date")
  defp missing_name(:tax_residency), do: pgettext("missing detail", "tax residency")
  defp missing_name(:pit2), do: pgettext("missing detail", "PIT-2")
  defp missing_name(:pit0), do: pgettext("missing detail", "other PIT-0 exemption declaration")
  defp missing_name(:tax_mode), do: pgettext("missing detail", "tax advances")

  defp missing_name(:preferential), do: pgettext("missing detail", "preferential advance declaration")

  defp missing_name(:copyright_costs), do: pgettext("missing detail", "50% copyright costs")
  defp missing_name(:ppk), do: pgettext("missing detail", "PPK participation")
  defp missing_name(:ppk_employee_rate), do: pgettext("missing detail", "employee PPK rate")
  defp missing_name(:employee_costs), do: pgettext("missing detail", "tax-deductible costs")
  defp missing_name(:youth_relief), do: pgettext("missing detail", "youth tax relief")
  defp missing_name(:student), do: pgettext("missing detail", "pupil or student status")

  defp missing_name(:student_until), do: pgettext("missing detail", "pupil or student status valid through")

  defp missing_name(:other_employment), do: pgettext("missing detail", "other insurance title")
  defp missing_name(:own_employer), do: pgettext("missing detail", "contract with own employer")
  defp missing_name(:sickness), do: pgettext("missing detail", "voluntary sickness insurance")
  defp missing_name(:request_year), do: pgettext("missing detail", "year of the annual request")

  defp missing_name(:prior_taxable_income), do: pgettext("missing detail", "earlier taxable income")

  defp missing_name(:prior_social_base), do: pgettext("missing detail", "earlier pension contribution base")

  defp missing_name(:prior_exempt_income), do: pgettext("missing detail", "earlier tax-free income")

  defp missing_name(:employer_ppk_income), do: pgettext("missing detail", "employer PPK contributions")

  defp missing_name(:employer_ppk_date), do: pgettext("missing detail", "employer PPK transfer date")

  defp missing_name(:account), do: pgettext("missing detail", "account number")
  defp missing_name(:recipient), do: pgettext("missing detail", "recipient name")
  # A fact the calculation asks for later still counts, until it gets words of its own.
  defp missing_name(_fact), do: pgettext("missing detail", "other details")

  # Where each gap can be filled in. The admin fills the account number on the profile tab, and
  # there too the declarations, once there is a contract, and what that contract itself lacks:
  # its type, its payment schedule, or a status that is not yet active. A contract gap with
  # nothing lacking there, such as a December payout date, needs a document. Monthly payroll facts
  # come only from an uploaded document, which also brings the contract. Anything else, such as
  # the date of birth or the name, only the person can give.
  @contract_gaps [:contract_type, :employment_active, :payout_date]
  @declaration_gaps [
    :applicable_declaration,
    :received_on,
    :applies_from,
    :tax_residency,
    :pit2,
    :pit0,
    :tax_mode,
    :preferential,
    :copyright_costs,
    :ppk,
    :ppk_employee_rate,
    :employee_costs,
    :youth_relief,
    :student,
    :student_until,
    :other_employment,
    :own_employer,
    :sickness,
    :request_year
  ]
  @document_gaps [
    :payout_date_basis,
    :gross,
    :hours_or_gross,
    :single_payment,
    :standard_pay,
    :insurance_unchanged,
    :prior_taxable_income,
    :prior_social_base,
    :prior_exempt_income,
    :employer_ppk_income,
    :employer_ppk_date
  ]

  defp filled_by(:account, _contract), do: :profile
  defp filled_by(:contract_type, %{contract_type: nil}), do: :profile
  defp filled_by(:employment_active, %{status: status}) when status != :active, do: :profile

  defp filled_by(:payout_date, %{payout_day: day, payout_month_offset: offset}) when is_nil(day) or is_nil(offset),
    do: :profile

  defp filled_by(gap, %{contract_type: type}) when gap in @declaration_gaps and type in [:uop, :uz, :uod], do: :profile

  defp filled_by(gap, _contract) when gap in @contract_gaps or gap in @declaration_gaps or gap in @document_gaps,
    do: :document

  defp filled_by(_gap, _contract), do: :person

  # The button follows the first of these that any gap allows: the admin fills it in on the
  # profile, adds a document, or can only look at the profile.
  defp fix_action(%{transfer: %{skip_reason: reason}}) when reason in @to_check, do: :check

  defp fix_action(entry) do
    filled_by = Enum.map(gaps(entry), &filled_by(&1, entry.contract))

    cond do
      :profile in filled_by -> :complete
      :document in filled_by -> :add_document
      true -> :see_profile
    end
  end

  # A payout that is calculated but cannot be sent has one gap, which its reason names.
  defp gaps(%{transfer: %{skip_reason: reason}}) when reason in [:no_account, :invalid_account], do: [:account]

  defp gaps(%{transfer: %{skip_reason: :no_recipient}}), do: [:recipient]
  defp gaps(entry), do: missing_details(entry)

  defp action_text(:check), do: pgettext("transfer batch", "Check")
  defp action_text(:complete), do: pgettext("transfer batch", "Complete")
  defp action_text(:add_document), do: pgettext("transfer batch", "Add document")
  defp action_text(:see_profile), do: pgettext("transfer batch", "View profile")

  # Says whose details, as a list of equal buttons does not.
  defp action_label(action, %{transfer: transfer}),
    do: "#{action_text(action)}: #{transfer.recipient || gettext("No name")}"

  defp skip_reason(:split_payment), do: pgettext("transfer batch", "Split payment")
  defp skip_reason(:repeated), do: pgettext("transfer batch", "Duplicate")
  defp skip_reason(:other_copy_paid), do: pgettext("transfer batch", "Another copy is paid")
  defp skip_reason(:already_paid), do: pgettext("transfer batch", "Paid")
  defp skip_reason(:payout_incomplete), do: pgettext("transfer batch", "Missing details")
  defp skip_reason(:payout_unsupported), do: pgettext("transfer batch", "Needs checking")
  defp skip_reason(:no_recipient), do: gettext("No recipient name")
  defp skip_reason(:foreign_currency), do: pgettext("transfer batch", "Other currency")
  defp skip_reason(:invalid_amount), do: pgettext("transfer batch", "Invalid amount")
  defp skip_reason(:tax_account), do: pgettext("transfer batch", "Taxes or ZUS")
  defp skip_reason(:no_account), do: gettext("No account number")
  defp skip_reason(:foreign_account), do: gettext("Foreign account")
  defp skip_reason(:invalid_account), do: gettext("Invalid account number")
  # A reason added later still shows with its transfer, until it gets words of its own.
  defp skip_reason(_reason), do: gettext("Not in the file")
end
