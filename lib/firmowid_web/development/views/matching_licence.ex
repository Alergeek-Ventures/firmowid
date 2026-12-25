defmodule FirmowidWeb.Development.Views.MatchingLicence do
  @moduledoc """
  Development-only preview of `Firmowid.Invoicing.Matching.Licence` on made-up
  events. Every number and level on the page comes from the rule itself.
  """
  use FirmowidWeb, :live_view

  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.Badge
  import FirmowidWeb.DesignSystem.Components.Card
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.Invoicing.Matching.Licence

  @guide_path "/development"

  @impl true
  def mount(_params, _session, socket) do
    undone = [event(1, 40, :disconnect_transactions, %{}) | auto_links(31)]
    relinked = [event(1, 41, :connect_transactions, %{"source" => "manual"}) | undone]

    cards = [
      {"Za mała próba", "Automat połączył 12 par. Nikt żadnej nie cofnął.", auto_links(12)},
      {"Awans", "Automat połączył 30 par. Nikt żadnej nie cofnął.", auto_links(30)},
      {"Cofnięte połączenie", "Automat połączył 31 par. Na końcu ktoś rozłączył najstarszą.", undone},
      {"Cofnięcie odwołane", "Jak wyżej, ale potem ktoś ręcznie połączył tę parę z powrotem.", relinked}
    ]

    {:ok,
     assign(socket,
       page_title: "Licencja automatu",
       guide_path: @guide_path,
       cards: for({title, history, events} <- cards, do: {title, history, Licence.assess(events)})
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto flex max-w-4xl flex-col gap-10 p-8">
      <header class="flex flex-col gap-2">
        <.link navigate={@guide_path} kind="text">← Development</.link>
        <h1 class="text-2xl font-medium">Licencja automatu: łączenie przelewów</h1>
        <p class="text-sm text-grey-700">
          Podgląd reguły na zmyślonych danych. Nie zmienia działania automatu.
        </p>
      </header>

      <div class="grid gap-6 md:grid-cols-2">
        <.card :for={{title, history, licence} <- @cards} gap_size="4">
          <.card_header>
            {title}
            <:actions>
              <.badge>{level_label(licence.level)}</.badge>
            </:actions>
          </.card_header>
          <p class="text-sm text-grey-700">{history}</p>
          <ul class="text-sm">
            <li>Z rzędu bez cofnięcia: {licence.streak}</li>
            <li>Cofnięte: {licence.undone}</li>
            <li :if={licence.to_next}>Do następnego poziomu: {licence.to_next}</li>
          </ul>
        </.card>
      </div>
    </div>
    """
  end

  defp level_label(:suggests), do: "Podpowiada"
  defp level_label(:asks), do: "Pyta o zgodę"
  defp level_label(:acts), do: "Robi sam"

  # One automatic link a day, each of its own invoice and transaction.
  defp auto_links(count) do
    for n <- 1..count do
      event(n, n, :connect_transactions, %{"source" => "auto_match", "confidence_score" => 0.9995})
    end
  end

  defp event(n, day, action, metadata) do
    %{
      record_id: "faktura-#{n}",
      action: action,
      occurred_at: DateTime.shift(~U[2026-01-01 08:00:00Z], day: day),
      data: %{"transaction_ids" => ["przelew-#{n}"]},
      metadata: metadata
    }
  end
end
