defmodule Storybook.Components.SegmentBar do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Variation

  def function, do: &FirmowidWeb.DesignSystem.Components.SegmentBar.segment_bar/1

  def variations do
    [
      %Variation{
        id: :default,
        attributes: %{id: "strona-faktury", label: "Filtry"},
        slots: [
          """
          <:segment patch="/skrzynka/faktury" active>Wszystkie</:segment>
          <:segment patch="/skrzynka/faktury/sprzedazowe">Sprzedażowe</:segment>
          <:segment patch="/skrzynka/faktury/zakupowe">Zakupowe</:segment>
          """
        ]
      },
      %Variation{
        id: :buttons,
        description: "Przyciski, gdy wybór nie trafia do adresu",
        attributes: %{id: "widok-historii", label: "Co pokazać"},
        slots: [
          """
          <:segment active>Rozmowy</:segment>
          <:segment>Notatki</:segment>
          """
        ]
      },
      %Variation{
        id: :fill,
        description: "Na całą szerokość, z liczbą w każdym filtrze",
        attributes: %{id: "faktury-do-wyboru", label: "Filtry", fill: true},
        slots: [
          """
          <:segment active count={5}>Niedopasowane</:segment>
          <:segment count={12}>Wszystkie</:segment>
          """
        ]
      }
    ]
  end
end
