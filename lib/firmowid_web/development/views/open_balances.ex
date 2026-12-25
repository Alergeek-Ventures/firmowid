defmodule FirmowidWeb.Development.Views.OpenBalances do
  @moduledoc """
  Development-only page of `Firmowid.Invoicing.OpenBalances`: who owed the company and whom it
  owed on the day in the address, with what was paid since.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Inputs
  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing.OpenBalances
  alias Firmowid.TimeFormatter

  # Dev-only routes: verified routes would warn in environments without them.
  @path "/development/rozrachunki"
  @guide_path "/development"

  @reasons %{
    no_issue_date: "brak daty wystawienia",
    no_payment_date: "poza dopasowaniem przelewów, nie wiadomo, czy i kiedy zapłacona",
    no_transfer: "inna płatność niż przelew, bez powiązanej transakcji",
    shared_transfer: "przelew opłaca kilka faktur",
    other_currency: "przelew albo korekta w innej walucie",
    undated_correction: "korekta bez daty wystawienia",
    collective_correction: "korekta zbiorcza",
    paid_correction: "przelew powiązany z korektą",
    corrected_correction: "korekta innej korekty",
    corrections_on_both_sides: "korekty sprzed tego dnia i po nim",
    wrong_sign: "kwota do zwrotu",
    overpaid: "nadpłata"
  }

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Rozrachunki na dzień",
       guide_path: @guide_path,
       documents: OpenBalances.documents(socket.assigns.ash_scope)
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    today = socket.assigns.timezone |> DateTime.now!() |> DateTime.to_date()
    day = past_day(params["dzien"], today) || today
    %{open: open, to_check: to_check} = OpenBalances.on(socket.assigns.documents, day)

    {:noreply,
     assign(socket,
       day: day,
       today: today,
       sides:
         for {side, title, later} <- [
               {:sales, "Kto był nam winien", "Wpłynęło później"},
               {:cost, "Komu byliśmy winni", "Zapłacono później"}
             ] do
           rows = Enum.filter(open, &(&1.document.side == side))

           %{
             side: side,
             title: title,
             later: later,
             rows: rows,
             totals: OpenBalances.totals(rows)
           }
         end,
       to_check: to_check
     )}
  end

  @impl true
  def handle_event("pick_day", %{"dzien" => day}, socket) do
    # A date still being typed comes empty.
    if past_day(day, socket.assigns.today),
      do: {:noreply, push_patch(socket, to: "#{@path}?dzien=#{day}")},
      else: {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex w-full max-w-6xl flex-col gap-10 px-4 py-6 md:px-10 md:py-8">
      <header class="flex flex-col gap-4">
        <.link navigate={@guide_path} kind="text" class="self-start">← Development</.link>
        <h1 class="page-title">Rozrachunki na dzień</h1>
        <form id="open-balances-day" phx-change="pick_day" phx-submit="pick_day">
          <.input
            type="date"
            id="day"
            name="dzien"
            label="Dzień"
            value={Date.to_iso8601(@day)}
            max={Date.to_iso8601(@today)}
            input_class="w-full sm:max-w-48"
          />
        </form>
        <p class="text-sm role-secondary">To nie jest saldo księgowe.</p>
      </header>

      <section :for={side <- @sides} id={"open-#{side.side}"} class="flex flex-col gap-3">
        <div class="flex flex-wrap items-baseline justify-between gap-x-6 gap-y-1">
          <h2 class="role-section">{side.title}</h2>
          <p class="role-figure">
            {if side.totals == [],
              do: "0",
              else: Enum.map_join(side.totals, " + ", &money(&1, side.side))}
          </p>
        </div>
        <div :if={side.rows != []} class="overflow-x-auto">
          <table class="w-full min-w-3xl text-sm">
            <thead>
              <tr class="border-b border-grey-200 text-left role-table-header">
                <th class="py-2 pr-4 font-normal">Kontrahent</th>
                <th class="py-2 pr-4 font-normal">Faktura</th>
                <th class="py-2 pr-4 text-right font-normal">Kwota</th>
                <th class="py-2 pr-4 text-right font-normal">Zapłacono do tego dnia</th>
                <th class="py-2 pr-4 text-right font-normal">Zostało</th>
                <th class="py-2 text-right font-normal">{side.later}</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={row <- side.rows} class="border-b border-grey-200 align-top">
                <td class="py-2 pr-4">{row.document.counterparty}</td>
                <td class="py-2 pr-4">{row.document.number}</td>
                <td class="py-2 pr-4 text-right text-nowrap tabular-nums">
                  {money(row.amount, side.side)}
                </td>
                <td class="py-2 pr-4 text-right text-nowrap tabular-nums">
                  {money(row.paid, side.side)}
                </td>
                <td class="py-2 pr-4 text-right role-amount text-nowrap">
                  {money(row.open, side.side)}
                </td>
                <td class="py-2 text-right text-nowrap tabular-nums">
                  <p :for={transfer <- row.paid_later}>
                    {money(transfer.amount, side.side)}, {TimeFormatter.format_date(transfer.date)}
                  </p>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <details :if={@to_check != []} id="to-check">
        <summary class="cursor-pointer role-subsection">
          Do sprawdzenia: {length(@to_check)}
        </summary>
        <ul class="mt-3 text-sm">
          <li
            :for={row <- @to_check}
            class="flex flex-wrap justify-between gap-x-6 border-b border-grey-200 py-2"
          >
            <span>{row.document.counterparty}, {row.document.number || "bez numeru"}</span>
            <span class="text-grey-600">{reason(row.reason)}</span>
          </li>
        </ul>
      </details>
    </div>
    """
  end

  defp past_day(value, today) do
    with true <- is_binary(value),
         {:ok, day} <- Date.from_iso8601(value),
         false <- Date.after?(day, today) do
      day
    else
      _invalid_or_future -> nil
    end
  end

  # Costs are stored negative and read here as what is owed.
  defp money(amount, :cost), do: amount |> Money.negate!() |> money(:sales)
  defp money(amount, :sales), do: Money.to_string!(amount, minimum_grouping_digits: 1)

  defp reason(reason), do: Map.fetch!(@reasons, reason)
end
