defmodule FirmowidWeb.Development.Views.PredictionMarket do
  @moduledoc """
  Development-only prototype of a team forecast market: small anonymous bets move one chance that
  a client pays on time, and a bank transfer later settles it. The question, the team's bets and
  the outcome are made up, and nothing is stored; reloading starts over.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Alert
  import Phoenix.Component, except: [link: 1]

  alias FirmowidWeb.Development.MarketMaker
  alias FirmowidWeb.Infrastructure.Utilities.PolishQuantity

  # Dev-only route: verified routes would warn in environments without it.
  @guide_path "/development"

  @stake 10
  @tokens 100

  @impl true
  def mount(_params, _session, socket) do
    bets =
      Enum.reduce([no: 20, no: 20, yes: 10], [], fn {side, tokens}, bets ->
        place(bets, :team, side, tokens)
      end)

    {:ok,
     assign(socket,
       page_title: "Giełda przeczuć",
       guide_path: @guide_path,
       hide_floating_assistant: true,
       bets: bets,
       resolved: false
     )}
  end

  @impl true
  def handle_event("bet", %{"side" => side}, socket) when side in ["yes", "no"] do
    %{bets: bets, resolved: resolved} = socket.assigns

    if can_bet?(bets, resolved),
      do: {:noreply, assign(socket, :bets, place(bets, :me, String.to_existing_atom(side), @stake))},
      else: {:noreply, socket}
  end

  def handle_event("resolve", _params, socket), do: {:noreply, assign(socket, :resolved, true)}

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        chance: chance(assigns.bets),
        balance: balance(assigns.bets, assigns.resolved),
        can_bet?: can_bet?(assigns.bets, assigns.resolved)
      )

    ~H"""
    <div class="mx-auto flex max-w-2xl flex-col gap-8 p-4 md:p-8">
      <header class="flex flex-col gap-3">
        <div><.link navigate={@guide_path} kind="text">← Development</.link></div>
        <h1 class="page-title">Giełda przeczuć</h1>
        <p class="role-body">Dane zmyślone, żetony bez wartości.</p>
      </header>

      <section class="flex flex-col gap-6">
        <h2 class="role-section text-balance">
          Czy do 15 marca klient zapłaci całą końcową fakturę za projekt „Nowa strona”?
        </h2>

        <div class="flex flex-col gap-1">
          <p class="role-label">Szansa według zespołu</p>
          <p id="market-chance" class="role-big-figure" aria-live="polite">{percent(@chance)}</p>
        </div>

        <div class="flex flex-col gap-3">
          <div class="flex flex-wrap gap-3">
            <.button
              :for={{side, label} <- [yes: "Postaw 10 na tak", no: "Postaw 10 na nie"]}
              type="button"
              variant="tertiary"
              phx-click="bet"
              phx-value-side={side}
              disabled={not @can_bet?}
            >
              {label}
            </.button>
          </div>
          <p id="market-balance" class="role-body tabular-nums">
            Masz {PolishQuantity.quantity(@balance, "żeton", "żetony", "żetonów")}
          </p>
        </div>
      </section>

      <ul id="market-bets" class="flex flex-col">
        <li :for={bet <- @bets} class="border-t border-grey-300 py-3 role-body tabular-nums">
          {bet_text(bet, @resolved)}
        </li>
      </ul>

      <div :if={not @resolved}>
        <.button type="button" variant="outline" phx-click="resolve">Pokaż wynik</.button>
      </div>
      <.alert :if={@resolved} id="market-result">
        Nie. Cała kwota wpłynęła 19 marca. Zespół dawał {percent(@chance)} szans na zapłatę w terminie.
      </.alert>
    </div>
    """
  end

  # Newest first; each bet starts from the chance the previous one left. The payout is rounded here,
  # so the payouts on the page add up to the balance.
  defp place(bets, who, side, tokens) do
    before = chance(bets)
    {later, payout} = MarketMaker.bet(before, side, tokens)

    [
      %{who: who, side: side, tokens: tokens, before: before, after: later, payout: round(payout)}
      | bets
    ]
  end

  defp chance([]), do: 0.5
  defp chance([last | _earlier]), do: last.after

  defp can_bet?(bets, resolved), do: not resolved and balance(bets, false) >= @stake

  # The outcome is staged: "no" always wins.
  defp balance(bets, resolved) do
    mine = Enum.filter(bets, &(&1.who == :me))
    won = if resolved, do: Enum.filter(mine, &(&1.side == :no)), else: []

    @tokens - Enum.sum_by(mine, & &1.tokens) + Enum.sum_by(won, & &1.payout)
  end

  defp bet_text(%{who: :team} = bet, _resolved), do: "Ktoś postawił #{movement(bet)}"
  defp bet_text(bet, false), do: "Twoje #{movement(bet)}, możliwa wypłata #{bet.payout}"
  defp bet_text(%{side: :no} = bet, true), do: "Twoje #{movement(bet)}, wypłata #{bet.payout}"
  defp bet_text(bet, true), do: "Twoje #{movement(bet)}, bez wypłaty"

  defp movement(bet) do
    "#{bet.tokens} na #{if bet.side == :yes, do: "tak", else: "nie"}: #{percent(bet.before)} → #{percent(bet.after)}"
  end

  defp percent(chance), do: "#{round(chance * 100)}%"
end
