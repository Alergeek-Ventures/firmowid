defmodule FirmowidWeb.Invoicing.Views.Matching do
  @moduledoc """
  How well the transfers get their invoices on their own: how many the automatic matching linked,
  how many a person did, how many wait, and the automatic links a person undid.

  Only shows: nothing here changes what the matching may do.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Core.UserRole
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.History
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.LocalDate
  alias FirmowidWeb.Analysis.Utilities.Periods
  alias FirmowidWeb.Inbox.Utilities.Navigation, as: InboxNavigation
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  # This month and the five before it.
  @months_back 5

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.ash_scope

    if UserRole.at_least?(scope.actor.member.role, :invoicing) do
      from = LocalDate.today() |> Date.beginning_of_month() |> Date.shift(month: -@months_back)

      {:ok,
       socket
       |> assign(page_title: "Łączenie przelewów", from: from)
       |> assign_async(:history, fn -> {:ok, %{history: History.summary(from, scope)}} end)}
    else
      {:ok, redirect(socket, to: InboxNavigation.inbox_path(:company))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="matching-history" class="mx-auto flex w-full max-w-284 flex-col gap-6 pt-4">
      <header class="flex flex-col items-start gap-2">
        <.link navigate={Navigation.transactions_list_path()} kind="text">
          <Lucideicons.arrow_left class="size-4" /> Transakcje
        </.link>
        <h1 class="page-title">Łączenie przelewów</h1>
        <p class="max-w-prose role-lead text-pretty text-grey-700">
          Firmowid sam łączy przelew z fakturą, gdy jest prawie pewien. Resztę zostawia Tobie.
        </p>
      </header>

      <.async_result :let={history} assign={@history}>
        <:loading>
          <div class="h-40 animate-pulse rounded-sm bg-grey-200" role="status">
            <span class="sr-only">Liczę przelewy</span>
          </div>
        </:loading>
        <.empty_state :if={history.months == []} title="Nie ma jeszcze przelewów do połączenia">
          <:icon><Lucideicons.arrow_left_right /></:icon>
          Gdy bank przyśle pierwsze przelewy, zobaczysz tu, ile z nich Firmowid połączył sam.
        </.empty_state>
        <div :if={history.months != []} class="flex flex-col gap-10">
          <.overview total={history.months |> Enum.map(&elem(&1, 1)) |> History.total()} from={@from} />
          <.months months={history.months} />
          <.undos undos={history.undos} />
        </div>
      </.async_result>
    </div>
    """
  end

  attr :total, :map, required: true
  attr :from, Date, required: true

  defp overview(assigns) do
    ~H"""
    <section id="matching-overview" class="flex flex-col gap-5 rounded-sm bg-white p-6">
      <p class="text-lg text-balance text-grey-900">
        Od {Firmowid.Cldr.Date.to_string!(@from, format: "MMMM")} Firmowid połączył sam
        <span class="tabular-nums">{@total.automatic} z {all(@total)}</span>
        przelewów.
      </p>
      <.share_bar counts={@total} class="h-3" />
      <dl class="flex flex-wrap gap-x-10 gap-y-4">
        <.figure label="Firmowid sam" value={@total.automatic} swatch="bg-moss-700" />
        <.figure label="Ręcznie" value={@total.manual} swatch="bg-moss-300" />
        <.figure label="Czeka na fakturę" value={@total.waiting} swatch="bg-grey-300" />
        <.figure
          :if={@total.unknown > 0}
          label="Połączone, bez zapisu jak"
          value={@total.unknown}
          swatch="bg-grey-200"
        />
      </dl>
    </section>
    """
  end

  attr :label, :string, required: true
  attr :value, :integer, required: true
  attr :swatch, :string, required: true

  defp figure(assigns) do
    ~H"""
    <div class="flex flex-col-reverse gap-1">
      <dt class="flex items-center gap-2 text-sm role-secondary">
        <span class={["size-2 shrink-0 rounded-full", @swatch]}></span>{@label}
      </dt>
      <dd class="role-figure">{@value}</dd>
    </div>
    """
  end

  attr :months, :list, required: true

  defp months(assigns) do
    ~H"""
    <section aria-labelledby="matching-months-title" class="@container flex flex-col gap-3">
      <h2 id="matching-months-title" class="role-section">Miesiąc po miesiącu</h2>
      <table class="-my-2 w-full border-separate border-spacing-x-0 border-spacing-y-2 text-sm tabular-nums">
        <thead>
          <tr class="role-table-header [&>th]:py-1 [&>th]:font-normal">
            <th scope="col" class="ps-4 text-start">Miesiąc</th>
            <th scope="col" class="hidden w-2/5 ps-6 text-start @2xl:table-cell">
              <span class="sr-only">Udział</span>
            </th>
            <th scope="col" class={number_cell()}>Firmowid</th>
            <th scope="col" class={number_cell()}>Ręcznie</th>
            <th scope="col" class={number_cell()}>Czeka</th>
            <th scope="col" class={["pe-4", number_cell()]}>Cofnięte</th>
          </tr>
        </thead>
        <tbody>
          <tr
            :for={{month, counts} <- @months}
            id={"matching-month-#{month}"}
            class="text-grey-900 *:h-12 *:bg-white *:first:rounded-s-sm *:last:rounded-e-sm"
          >
            <th scope="row" class="ps-4 text-start font-medium">
              <.link
                kind="unstyled"
                navigate={
                  Navigation.invoicing_index_path(%{
                    month: month,
                    filter: :transactions,
                    subfilter: nil
                  })
                }
                class="underline decoration-transparent underline-offset-[.2em] hover:decoration-current"
              >
                <span class="@lg:hidden">{Periods.month_name(month, "LLL")}</span>
                <span class="hidden @lg:inline">{Periods.month_name(month, "LLLL y")}</span>
              </.link>
            </th>
            <td class="hidden ps-6 @2xl:table-cell"><.share_bar counts={counts} class="h-2" /></td>
            <td class={number_cell()}>{counts.automatic}</td>
            <td class={number_cell()}>{counts.manual}</td>
            <td class={number_cell()}>
              <span :if={counts.waiting == 0} class="text-grey-600">0</span>
              <.link
                :if={counts.waiting > 0}
                kind="unstyled"
                navigate={
                  Navigation.invoicing_index_path(%{
                    month: month,
                    filter: :transactions,
                    subfilter: :niedopasowane
                  })
                }
                class="underline underline-offset-[.2em]"
              >{counts.waiting}</.link>
            </td>
            <td class={[
              "pe-4",
              number_cell(),
              if(counts.undone > 0, do: "font-medium text-brick-700", else: "text-grey-600")
            ]}>
              {counts.undone}
            </td>
          </tr>
        </tbody>
      </table>
    </section>
    """
  end

  attr :undos, :list, required: true

  defp undos(assigns) do
    ~H"""
    <section aria-labelledby="matching-undos-title" class="flex flex-col gap-3">
      <div class="flex flex-col gap-1">
        <h2 id="matching-undos-title" class="role-section">Cofnięte połączenia Firmowida</h2>
        <p class="max-w-prose text-sm role-secondary">
          Cofnięcie to jedyny znak pomyłki, jaki znamy. O potwierdzenie dobrych połączeń nie pytamy.
        </p>
      </div>
      <.empty_state :if={@undos == []} size="small" title="Nikt nie cofnął żadnego połączenia">
        <:icon><Lucideicons.check /></:icon>
      </.empty_state>
      <ul :if={@undos != []} class="flex flex-col gap-2">
        <li
          :for={undo <- @undos}
          class="group relative flex items-center gap-4 rounded-sm bg-white px-4 py-3 max-sm:flex-col max-sm:items-stretch max-sm:gap-2"
        >
          <div class="flex min-w-0 flex-1 flex-col gap-0.5">
            <.link
              kind="unstyled"
              navigate={Navigation.transaction_show_path(undo.transaction, nil)}
              class="truncate role-card-title-dense group-hover:underline after:absolute after:inset-0 after:content-['']"
            >
              {undo.transaction.counterparty_display_name}
            </.link>
            <p class="text-sm role-secondary">
              Firmowid wybrał {invoice_name(undo.invoice)} · cofnięte {Calendar.strftime(
                undo.undone_at,
                "%d.%m.%Y"
              )}
            </p>
          </div>
          <.badge tone={now_tone(undo.now)} class="max-sm:self-start">{now_label(undo.now)}</.badge>
          <p class="w-32 text-end role-amount max-sm:w-auto max-sm:text-start">
            {undo.transaction.amount}
          </p>
        </li>
      </ul>
    </section>
    """
  end

  attr :counts, :map, required: true
  attr :class, :string, required: true

  # Every transfer of the period as one bar, in the order of the legend.
  defp share_bar(assigns) do
    ~H"""
    <span
      class={["flex w-full gap-0.5 overflow-hidden rounded-xs", @class]}
      aria-hidden="true"
    >
      <span
        :for={
          {key, color} <- [
            automatic: "bg-moss-700",
            manual: "bg-moss-300",
            waiting: "bg-grey-300",
            unknown: "bg-grey-200"
          ]
        }
        :if={@counts[key] > 0}
        class={color}
        style={"flex: #{@counts[key]} 0 0"}
      />
    </span>
    """
  end

  defp number_cell, do: "w-22 ps-2 text-end @lg:w-26"

  defp all(counts), do: counts.automatic + counts.manual + counts.waiting + counts.unknown

  defp now_label(:same_again), do: "Firmowid połączył to samo ponownie"
  defp now_label(:other), do: "Ma inną fakturę"
  defp now_label(:waiting), do: "Czeka na fakturę"
  defp now_label(:settled), do: "Nie wymaga faktury"

  defp now_tone(:same_again), do: "danger"
  defp now_tone(:other), do: "success"
  defp now_tone(_other), do: "neutral"

  defp invoice_name(nil), do: "fakturę, której już nie ma"

  defp invoice_name(%CostInvoice{} = invoice),
    do: "#{invoice.invoice_identifier} (#{invoice.effective_seller_display_name})"

  defp invoice_name(%SalesInvoice{} = invoice),
    do: "#{invoice.invoice_number} (#{invoice.effective_buyer_display_name_label})"
end
