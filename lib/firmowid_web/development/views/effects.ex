defmodule FirmowidWeb.Development.Views.Effects do
  @moduledoc """
  Development-only prototype of paying for results: a monthly bill for the payments Firmowid
  matched to invoices without the user, next to today's plan prices. The rate is made up. The bill
  charges each link between a transfer and an invoice, and reads the current ones, so a match that
  was undone is not on it.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Link
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Billing.Month
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Finances
  alias Firmowid.Invoicing.Matching.RegressionPredictor
  alias FirmowidWeb.Analysis.Utilities.Periods
  alias FirmowidWeb.Billing.Utilities.Worksheet

  # Dev-only route: verified routes would warn in environments without it.
  @guide_path "/development"

  # Net PLN per match, so a plan's price is also the number of matches it equals.
  @rate Decimal.new(1)

  @impl true
  def mount(_params, _session, socket) do
    current = Month.current()
    months = [Date.shift(current, month: -1), current]

    {:ok,
     assign(socket,
       page_title: "Rachunek za załatwione sprawy",
       guide_path: @guide_path,
       bills: Enum.map(months, &bill(&1, socket.assigns.ash_scope))
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex w-full max-w-5xl flex-col gap-8 p-4 md:p-8">
      <header class="flex flex-col gap-3">
        <div><.link navigate={@guide_path} kind="text">← Development</.link></div>
        <h1 class="page-title">Rachunek za załatwione sprawy</h1>
        <p class="role-body">Prototyp. Stawka 1 zł netto jest zmyślona, cennik się nie zmienia.</p>
      </header>

      <div class="grid items-start gap-8 lg:grid-cols-[1fr_18rem]">
        <div class="flex flex-col gap-10">
          <.bill :for={bill <- @bills} bill={bill} />
        </div>

        <aside class="flex flex-col gap-2">
          <h2 class="role-subsection">Dzisiejszy abonament, netto za miesiąc</h2>
          <dl class="flex flex-col">
            <div
              :for={plan <- PlanCatalog.paid_plans()}
              class="flex justify-between gap-3 border-t border-grey-300 py-2"
            >
              <dt class="role-body">{Worksheet.plan_label(plan)}</dt>
              <dd class="role-amount">
                {Worksheet.format_money(PlanCatalog.net_price_pln(plan, :monthly))}
              </dd>
            </div>
          </dl>
        </aside>
      </div>
    </div>
    """
  end

  attr :bill, :map, required: true

  defp bill(assigns) do
    ~H"""
    <section id={"bill-#{@bill.month}"} class="flex flex-col gap-2">
      <h2 class="role-section">{Periods.month_name(@bill.month, "LLLL y")}</h2>

      <p :if={@bill.items == []} class="role-body">Nic nie dopasowaliśmy sami. Płacisz 0 zł.</p>

      <h3 :if={@bill.items != []} class="role-subsection">Przelewy dopasowane bez Ciebie</h3>
      <ul :if={@bill.items != []} class="flex flex-col">
        <li :for={item <- @bill.items}>
          <.link
            kind="unstyled"
            navigate={~p"/transakcje/#{item.transaction_id}"}
            class="grid grid-cols-[1fr_auto_3.5rem] items-baseline gap-3 border-t border-grey-300 py-3 hover:bg-white"
          >
            <span class="flex min-w-0 flex-col">
              <span class="text-xs role-secondary tabular-nums">{Firmowid.Cldr.Date.to_string!(
                item.date,
                format: "d.MM"
              )}</span>
              <span class="role-body wrap-anywhere">{item.name}</span>
            </span>
            <span class="role-body whitespace-nowrap tabular-nums">{Money.to_string!(item.amount,
              minimum_grouping_digits: 1
            )}</span>
            <span class="text-right role-amount whitespace-nowrap">{Worksheet.format_money(@bill.rate)}</span>
          </.link>
        </li>
      </ul>

      <p :if={@bill.others > 0} class="border-t border-grey-300 py-3 text-sm role-secondary">
        Połączone inaczej: {@bill.others} · 0 zł
      </p>
      <p class="flex items-baseline justify-between gap-3 border-t border-grey-900 pt-3">
        <span class="role-card-title">Razem netto</span>
        <span data-total class="role-figure-main">{Worksheet.format_money(@bill.total)}</span>
      </p>
    </section>
    """
  end

  defp bill(month, scope) do
    links =
      %{date_from: month, date_to: Date.end_of_month(month), reconciliation: :matched}
      |> Finances.list_transactions!(scope: scope)
      |> Enum.flat_map(&links(&1.id, scope))

    {billed, others} = Enum.split_with(links, &matched_alone?(&1.match))

    %{
      month: month,
      items: Enum.sort_by(billed, & &1.date, Date),
      others: length(others),
      rate: @rate,
      total: Decimal.mult(@rate, length(billed))
    }
  end

  # Every invoice linked to the transaction, with how that link came to be.
  defp links(transaction_id, scope) do
    match = {:transaction_match, %{transaction_id: transaction_id}}

    transaction =
      Finances.get_transaction!(transaction_id,
        load: [
          cost_invoices: [:effective_seller_display_name, match],
          sales_invoices: [:effective_buyer_display_name_label, match]
        ],
        scope: scope
      )

    for {invoice, name} <-
          Enum.map(transaction.cost_invoices, &{&1, &1.effective_seller_display_name}) ++
            Enum.map(transaction.sales_invoices, &{&1, &1.effective_buyer_display_name_label}) do
      %{
        transaction_id: transaction_id,
        date: transaction.booking_date,
        amount: transaction.amount,
        name: name,
        match: invoice.transaction_match
      }
    end
  end

  # An invoice uploaded on a transaction's page is also linked automatically, from a lower score.
  # At the full one it cannot be told apart, so it is billed.
  defp matched_alone?(%{source: :auto_match, confidence_score: score}) when is_number(score),
    do: RegressionPredictor.confident_match?(score)

  defp matched_alone?(_match), do: false
end
