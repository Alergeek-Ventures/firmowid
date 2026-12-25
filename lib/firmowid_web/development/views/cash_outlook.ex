defmodule FirmowidWeb.Development.Views.CashOutlook do
  @moduledoc """
  Development-only prototype of a 30-day cash outlook: how much the known payments need in the
  account today, and the dated list that proves it. It opens with made-up payments;
  `?dane=firma` reads the signed-in company.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Analysis.CashOutlook
  alias FirmowidWeb.Inbox.Utilities.Queue

  # Dev-only routes: verified routes would warn in environments without them.
  @guide_path "/development"
  @path "/development/prognoza-gotowki"

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Prognoza gotówki na 30 dni",
       guide_path: @guide_path,
       path: @path
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    today = socket.assigns.timezone |> DateTime.now!() |> DateTime.to_date()
    company? = params["dane"] == "firma"

    entries =
      if company?, do: CashOutlook.entries(socket.assigns.ash_scope, today), else: example(today)

    {:noreply, assign(socket, company?: company?, today: today, outlook: CashOutlook.build(entries, today))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex max-w-3xl flex-col gap-8 p-4 md:p-8">
      <header class="flex flex-col gap-3">
        <div><.link navigate={@guide_path} kind="text">← Development</.link></div>
        <h1 class="page-title">Prognoza gotówki na 30 dni</h1>
        <nav aria-label="Dane prognozy" class="flex gap-1.5">
          <.link
            :for={
              {label, company?, href} <- [
                {"Przykład", false, @path},
                {"Dane firmy", true, "#{@path}?dane=firma"}
              ]
            }
            kind="unstyled"
            patch={href}
            aria-current={@company? == company? && "page"}
            class={[
              "rounded-full px-2.5 py-1 text-xs transition-colors",
              if(@company? == company?,
                do: "bg-grey-900 text-white",
                else: "bg-white text-grey-700 hover:bg-grey-200"
              )
            ]}
          >
            {label}
          </.link>
        </nav>
      </header>

      <section id="cash-outlook-answer" class="flex flex-col gap-2">
        <p class="role-section text-balance">
          <%= cond do %>
            <% @outlook.rows == [] -> %>
              Brak znanych płatności na najbliższe 30 dni.
            <% @outlook.low_on -> %>
              Na znane płatności potrzebujesz dziś na koncie co najmniej <span class="whitespace-nowrap tabular-nums">{money(@outlook.needed)}</span>. Najniżej będzie {Firmowid.Cldr.Date.to_string!(
                @outlook.low_on,
                format: "d MMMM"
              )}.
            <% true -> %>
              Znane wpływy pokrywają znane płatności.
          <% end %>
        </p>
        <p class="role-body">
          Zakładamy, że klienci zapłacą w terminie. Nie ma tu pensji, których nie wpisano, ani przyszłej sprzedaży.
        </p>
      </section>

      <.payments
        :if={@outlook.rows != []}
        id="cash-outlook-rows"
        rows={@outlook.rows}
        low={low_row(@outlook)}
        today={@today}
      />

      <section :if={@outlook.overdue != []} class="flex flex-col gap-2">
        <h2 class="role-section">Zaległe, poza kwotą</h2>
        <.payments id="cash-outlook-overdue" rows={@outlook.overdue} today={@today} />
      </section>

      <section :if={@outlook.foreign != []} class="flex flex-col gap-2">
        <h2 class="role-section">Inne waluty, poza kwotą</h2>
        <.payments id="cash-outlook-foreign" rows={@outlook.foreign} today={@today} />
      </section>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :rows, :list, required: true
  attr :low, :map, default: nil
  attr :today, Date, required: true

  defp payments(assigns) do
    assigns = assign(assigns, :balance?, match?([%{balance: _} | _], assigns.rows))

    ~H"""
    <table id={@id} class="-mx-3 w-[calc(100%+1.5rem)]">
      <thead>
        <tr class="text-left role-table-header">
          <th scope="col" class="px-3 py-2 font-normal">Płatność</th>
          <th scope="col" class="px-3 py-2 text-right font-normal">Kwota</th>
          <th :if={@balance?} scope="col" class="px-3 py-2 text-right font-normal">Saldo od zera</th>
        </tr>
      </thead>
      <tbody>
        <tr
          :for={row <- @rows}
          class={["border-t border-grey-300 align-top", row == @low && "bg-white"]}
          data-lowest={row == @low}
        >
          <td class="p-3">
            <span class="block text-xs role-secondary tabular-nums">
              {Queue.short_date(row.date, @today)}<span :if={row == @low}> · najniższy punkt</span>
            </span>
            <span class="block role-body wrap-anywhere text-grey-900">{row.label}</span>
          </td>
          <td class="p-3 text-right role-amount whitespace-nowrap">{money(row.amount)}</td>
          <td :if={@balance?} class="p-3 text-right role-amount whitespace-nowrap">
            {money(row.balance)}
          </td>
        </tr>
      </tbody>
    </table>
    """
  end

  # The first row at the lowest balance; none when the balance never falls below zero.
  defp low_row(%{low_on: nil}), do: nil
  defp low_row(outlook), do: Enum.min_by(outlook.rows, & &1.balance, Money)

  defp money(amount), do: Money.to_string!(amount, minimum_grouping_digits: 1)

  # Two clients, two costs, taxes and salaries: money runs low mid-period, before the second client pays.
  defp example(today) do
    for {days, amount, label} <- [
          {3, "-1230.00", "Biuro na Wynajem · FV/118"},
          {6, "8610.00", "Acme Sp. z o.o. · FV/41"},
          {9, "-1773.96", "ZUS"},
          {11, "-14200.00", "Pensje, wpisane ręcznie"},
          {14, "-3910.00", "VAT"},
          {17, "-492.00", "Przykładowy Hosting · 2207"},
          {21, "18450.00", "Studio Przykład · FV/42"}
        ] do
      %{date: Date.add(today, days), amount: Money.new!(:PLN, amount), label: label}
    end
  end
end
