defmodule Storybook.Components.EmptyState do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation
  alias PhoenixStorybook.Stories.VariationGroup

  @slots [
    """
    <:icon><.figma_icon name="faktury" /></:icon>
    Dodaj pierwszą fakturę albo połącz firmę z KSeF, a faktury pojawią się tutaj same.
    <:action><.button type="button" variant="tertiary" size="small">Dodaj fakturę</.button></:action>
    """
  ]

  def function, do: &FirmowidWeb.DesignSystem.Components.EmptyState.empty_state/1

  def imports do
    [
      {FirmowidWeb.DesignSystem.Components.FigmaIcon, figma_icon: 1},
      {FirmowidUI.Components.Button, button: 1}
    ]
  end

  def attributes, do: [%Attr{id: :size, type: :string}, %Attr{id: :title, type: :string}]

  def variations do
    [
      %Variation{id: :default, attributes: %{title: "Nie masz jeszcze faktur"}, slots: @slots},
      %VariationGroup{
        id: :sizes,
        description: "Rozmiary",
        variations:
          for size <- ~w(big small) do
            %Variation{
              id: String.to_atom(size),
              attributes: %{title: "Nie masz jeszcze faktur", size: size},
              slots: @slots
            }
          end
      }
    ]
  end
end
