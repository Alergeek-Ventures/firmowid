defmodule FirmowidWeb.Payments.Views.PaymentFile do
  @moduledoc """
  Picks unpaid cost invoices, or a month's payouts, and downloads one file with their transfers to
  import in the bank. What is listed is what the file states, and nothing is marked as paid.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Alert
  import FirmowidWeb.DesignSystem.Components.Badge
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.EmptyState
  import FirmowidWeb.DesignSystem.Components.MonthPicker
  import FirmowidWeb.Invoicing.Components.SellerAccountWarning
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Finances
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.PaymentFile
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceTransfers
  alias Firmowid.LocalDate
  alias Firmowid.Payroll.PayoutTransfers
  alias Firmowid.TimeFormatter
  alias FirmowidUI.Components.Inputs
  alias FirmowidWeb.Infrastructure.Hooks.RequireAdmin
  alias FirmowidWeb.Infrastructure.UserAuth
  alias FirmowidWeb.Management.Utilities.Navigation, as: ManagementNavigation
  alias FirmowidWeb.Payments.Utilities.Navigation
  alias FirmowidWeb.Payroll.Components.MonthlyPayout

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, gettext("Payment file"))}
  end

  # A patch can change the live action without another mount, so the access is checked here.
  @impl true
  def handle_params(params, _uri, socket) do
    case authorize(socket.assigns.live_action, socket) do
      {:cont, socket} ->
        accounts =
          [scope: socket.assigns.ash_scope]
          |> Finances.list_bank_accounts!()
          |> Enum.filter(&PaymentFile.payer_account?/1)

        account = Enum.find(accounts, List.first(accounts), & &1.is_default)

        {:noreply,
         socket
         |> assign(:month, ManagementNavigation.parse_month(params))
         |> assign(:accounts, accounts)
         |> assign(:account_id, account && account.id)
         |> assign(:selected, MapSet.new())
         |> assign_transfers()}

      {:halt, socket} ->
        {:noreply, socket}
    end
  end

  defp authorize(:payouts, socket), do: RequireAdmin.on_mount(:default, %{}, %{}, socket)

  defp authorize(:invoices, %{assigns: assigns} = socket) do
    if Ash.can?({CostInvoice, :list}, assigns.ash_scope),
      do: {:cont, socket},
      else:
        {:halt,
         redirect(socket,
           to: UserAuth.signed_in_path_for_user(assigns.current_user, assigns.current_org.id)
         )}
  end

  defp assign_transfers(socket) do
    {ready, skipped} = socket.assigns |> load() |> Enum.split_with(&is_nil(&1.skip_reason))
    ids = MapSet.new(ready, & &1.id)

    socket
    |> assign(ready: ready, skipped: skipped)
    |> update(:selected, &MapSet.intersection(&1, ids))
  end

  defp load(%{live_action: :invoices, ash_scope: scope}), do: InvoiceTransfers.list(scope)

  defp load(%{live_action: :payouts, month: month, ash_scope: scope}), do: PayoutTransfers.list(month, scope)

  @impl true
  def render(assigns) do
    chosen = chosen(assigns.ready, assigns.selected)

    assigns =
      assign(assigns,
        chosen_count: length(chosen),
        total: chosen |> Enum.map(& &1.transfer) |> PaymentFile.total(),
        all?: assigns.ready != [] and length(chosen) == length(assigns.ready)
      )

    ~H"""
    <div class="mx-auto flex w-full max-w-284 flex-col gap-6">
      <header class="flex flex-wrap items-end justify-between gap-4">
        <h1 class="page-title">
          {gettext("Payment file")}
          <.badge class="align-middle">BETA</.badge>
        </h1>
        <.month_picker
          :if={@live_action == :payouts}
          id="month"
          show_on_mobile
          selected_date={@month}
        />
      </header>

      <.alert id="payment-file-beta">
        {gettext(
          "We are still checking this file with different banks, so tell us how yours handled it."
        )}
        <:actions>
          <.button
            type="button"
            variant="outline"
            size="small"
            phx-click={show_modal("support-modal")}
          >
            {pgettext("sidebar", "Feedback")}
          </.button>
        </:actions>
      </.alert>

      <.empty_state
        :if={@ready == [] and @skipped == []}
        title={
          if @live_action == :invoices,
            do: gettext("No unpaid cost invoices from the last 6 months"),
            else: gettext("No payouts in this month")
        }
      />

      <form
        :if={@ready != []}
        id="payment-file"
        phx-change="select"
        phx-submit="download"
        phx-hook=".PaymentFile"
        class="flex flex-col gap-2"
      >
        <script :type={Phoenix.LiveView.ColocatedHook} name=".PaymentFile">
          export default {
            mounted() {
              this.handleEvent("payment-file", ({ name, content }) => {
                const bytes = Uint8Array.from(atob(content), char => char.charCodeAt(0));
                const link = document.createElement("a");
                link.href = URL.createObjectURL(new Blob([bytes], { type: "application/octet-stream" }));
                link.download = name;
                document.body.appendChild(link);
                link.click();
                link.remove();
                URL.revokeObjectURL(link.href);
              });
            }
          }
        </script>
        <label class="flex w-fit cursor-pointer items-center gap-3 px-4 py-1 role-table-header">
          <input
            type="checkbox"
            id="select-all"
            name="all"
            checked={@all?}
            phx-change="select_all"
            class={checkbox_styles()}
          />
          {gettext("Select all")}
        </label>

        <ul id="transfers" class="flex flex-col gap-2">
          <li :for={row <- @ready} id={"transfer-#{row.id}"} class="rounded-sm bg-white">
            <.row row={row} live_action={@live_action} month={@month}>
              <:checkbox>
                <input
                  type="checkbox"
                  id={"select-#{row.id}"}
                  name="transfers[]"
                  value={row.id}
                  checked={MapSet.member?(@selected, row.id)}
                  aria-label={gettext("Add the transfer to %{name}", name: row.transfer.recipient)}
                  class={checkbox_styles()}
                />
              </:checkbox>
            </.row>
            <%!-- The number is worth checking once it is about to be paid. --%>
            <div :if={MapSet.member?(@selected, row.id) and row[:account_change]} class="px-4 pb-4">
              <.seller_account_warning
                id={"account-warning-#{row.id}"}
                change={row.account_change}
                read_from_document?={row.read_from_document?}
              />
            </div>
          </li>
        </ul>

        <div class="bottom-0 mt-4 flex flex-col gap-3 rounded-sm border border-grey-200 bg-white p-4 md:sticky">
          <div class="flex flex-wrap items-end justify-between gap-4">
            <Inputs.input
              :if={@accounts != []}
              type="select"
              id="payer-account"
              name="account"
              label={gettext("Pay from")}
              value={@account_id}
              options={Enum.map(@accounts, &{account_label(&1), &1.id})}
              container_class="w-full md:w-110"
            />
            <p :if={@accounts == []} class="text-sm text-grey-900">
              {gettext("To download the file, add your company's PLN account in the settings.")}
            </p>
            <div class="flex items-center gap-4 max-md:w-full max-md:justify-between">
              <p id="payment-file-total" class="text-end">
                <span class="block text-sm role-secondary">
                  {ngettext("%{count} transfer", "%{count} transfers", @chosen_count)}
                </span>
                <span class="block role-figure">{@total}</span>
              </p>
              <.button
                type="submit"
                variant="special"
                disabled={@chosen_count == 0 or @accounts == []}
              >
                <.figma_icon name="download" /> {gettext("Download file")}
              </.button>
            </div>
          </div>
          <%!-- Named are only the banks whose documentation confirms the format, see
               `Firmowid.Finances.PaymentFile`. --%>
          <p class="text-sm role-secondary">
            {gettext(
              "In your bank, import it as Elixir-O with CP852 encoding. The file follows the documentation of %{banks}.",
              banks: "mBank, PKO BP, Bank Millennium, Alior Bank, BNP Paribas"
            )}
          </p>
        </div>
      </form>

      <section :if={@skipped != []} id="skipped-transfers" class="flex flex-col gap-2">
        <h2 class="px-4 role-section">{gettext("Not in the file")}</h2>
        <ul class="flex flex-col gap-2">
          <li :for={row <- @skipped} id={"skipped-#{row.id}"} class="rounded-sm bg-white">
            <.row row={row} live_action={@live_action} month={@month} />
          </li>
        </ul>
      </section>
    </div>
    """
  end

  attr :row, :map, required: true
  attr :live_action, :atom, required: true
  attr :month, Date, required: true
  slot :checkbox

  defp row(assigns) do
    ~H"""
    <div class="flex items-start gap-3 p-4">
      <div :if={@checkbox != []} class="flex h-5 items-center">{render_slot(@checkbox)}</div>
      <div class="grid min-w-0 flex-1 gap-x-6 gap-y-1 md:grid-cols-[minmax(0,1fr)_17rem_8rem]">
        <div class="flex min-w-0 flex-col gap-1">
          <div class="flex flex-wrap items-center gap-2">
            <.link
              kind="unstyled"
              navigate={details_path(@live_action, @row.id, @month)}
              class="role-card-title-dense wrap-anywhere hover:underline"
            >
              {if @row.transfer.recipient == "", do: "—", else: @row.transfer.recipient}
            </.link>
            <.badge :if={@row[:account_change]} tone="danger">
              {badge_label()}
            </.badge>
          </div>
          <p class="text-sm role-secondary wrap-anywhere">{@row.transfer.title}</p>
          <p :if={@row.skip_reason} class="text-sm font-medium text-grey-900">
            {skip_label(@row.skip_reason)}
          </p>
          <p
            :if={!@row.skip_reason && @row[:read_from_document?] && !@row[:account_change]}
            class="text-sm text-grey-900"
          >
            {gettext("Read from the document: compare the account with the invoice.")}
          </p>
        </div>
        <p class="font-mono text-xs/5 text-grey-700">
          {if @row.transfer.account,
            do: @row.transfer.account |> AccountNumber.groups() |> Enum.join(" "),
            else: "—"}
        </p>
        <div class="flex items-baseline gap-3 md:flex-col md:items-end md:gap-1">
          <p class="role-amount text-nowrap text-grey-900">{@row.transfer.amount || "—"}</p>
          <p :if={@row[:due_on]} class="text-sm role-secondary text-nowrap">
            {gettext("due %{date}", date: TimeFormatter.format_date(@row.due_on))}
          </p>
        </div>
      </div>
    </div>
    """
  end

  @impl true
  def handle_event("select", params, socket) do
    rows = chosen(socket.assigns.ready, MapSet.new(params["transfers"] || []))

    {:noreply,
     socket
     |> assign(:selected, MapSet.new(rows, & &1.id))
     |> assign(:account_id, params["account"] || socket.assigns.account_id)}
  end

  # An event of its own also keeps this box out of what LiveView sends to recover the form after
  # a reconnect, which must bring back the selection and not select everything.
  def handle_event("select_all", params, socket) do
    rows = if params["all"], do: socket.assigns.ready, else: []
    {:noreply, assign(socket, :selected, MapSet.new(rows, & &1.id))}
  end

  def handle_event("change-month", %{"month" => month}, socket) do
    month = ManagementNavigation.parse_month(%{"miesiac" => month})
    {:noreply, push_patch(socket, to: Navigation.payouts_path(month))}
  end

  # The file must state what the list showed, so data changed since then is shown first.
  def handle_event("download", _params, socket) do
    shown = chosen(socket.assigns.ready, socket.assigns.selected)
    socket = assign_transfers(socket)
    account = Enum.find(socket.assigns.accounts, &(&1.id == socket.assigns.account_id))

    cond do
      shown == [] or is_nil(account) ->
        {:noreply, socket}

      chosen(socket.assigns.ready, socket.assigns.selected) != shown ->
        {:noreply,
         LiveToast.put_toast(
           socket,
           :error,
           gettext("The transfers have changed. Check the list and download the file again.")
         )}

      true ->
        today = LocalDate.today()
        payer = %{account: account.iban, name: socket.assigns.current_org.name}
        content = shown |> Enum.map(& &1.transfer) |> PaymentFile.encode(payer, today)

        {:noreply,
         socket
         |> push_event("payment-file", %{
           name: "przelewy-#{today}.pli",
           content: Base.encode64(content)
         })
         |> LiveToast.put_toast(:success, downloaded_label(socket.assigns.live_action))}
    end
  end

  defp chosen(rows, ids), do: Enum.filter(rows, &MapSet.member?(ids, &1.id))

  defp downloaded_label(:invoices),
    do: gettext("File downloaded. The invoices stay unpaid until the payments show up in your bank account.")

  defp downloaded_label(:payouts), do: gettext("File downloaded. Import it in your bank to send the transfers.")

  defp details_path(:invoices, id, _month), do: ~p"/kosztowe/#{id}"

  defp details_path(:payouts, id, month), do: ManagementNavigation.employee_path(id, %{miesiac: month})

  defp account_label(account) do
    number = account.iban |> AccountNumber.key() |> AccountNumber.groups() |> Enum.join(" ")
    if account.name in [nil, ""], do: number, else: "#{account.name} · #{number}"
  end

  defp checkbox_styles do
    "size-4 shrink-0 cursor-pointer rounded-sm border border-grey-700 text-grey-900 focus:ring-0 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-(--focus-ring)"
  end

  defp skip_label(:currency), do: gettext("Only transfers in PLN")
  defp skip_label(:no_amount), do: gettext("Nothing to pay")
  defp skip_label(:no_recipient), do: gettext("No recipient name")
  defp skip_label(:no_account), do: gettext("No account number")
  defp skip_label(:foreign_account), do: gettext("Foreign bank account")
  defp skip_label(:invalid_account), do: gettext("Incorrect account number")
  defp skip_label(:tax_or_zus), do: gettext("Taxes and ZUS need a different kind of transfer")
  defp skip_label(:split_payment), do: gettext("Split payment")

  defp skip_label(:maybe_split_payment), do: gettext("Over PLN 15,000: check the invoice for split payment")

  defp skip_label(:already_paid), do: gettext("Already paid")
  defp skip_label({:not_calculated, payout}), do: MonthlyPayout.status_label(payout)
end
