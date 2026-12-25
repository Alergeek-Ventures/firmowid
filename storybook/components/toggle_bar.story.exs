defmodule Storybook.Components.ToggleBar do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Variation

  def function, do: &FirmowidWeb.DesignSystem.Components.SegmentBar.toggle_bar/1

  def variations do
    [
      %Variation{
        id: :default,
        attributes: %{id: "typy-wynikow", label: "Pokaż tylko"},
        slots: [
          """
          <:toggle chosen count={5}>Sprzedaż</:toggle>
          <:toggle chosen>Zakupy</:toggle>
          <:toggle count={3}>Transakcje</:toggle>
          <:toggle>Kontrahenci</:toggle>
          """
        ]
      },
      %Variation{
        id: :none_chosen,
        description: "Nic niezaznaczone znaczy wszystko",
        attributes: %{id: "kategorie-skrzynki", label: "Pokaż tylko"},
        slots: [
          """
          <:toggle count={12}>Transakcje</:toggle>
          <:toggle count={8}>Zespół</:toggle>
          <:toggle count={1}>Ustawienia</:toggle>
          """
        ]
      }
    ]
  end
end
