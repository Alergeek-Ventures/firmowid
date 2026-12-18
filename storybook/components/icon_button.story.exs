defmodule Storybook.Components.IconButton do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation
  alias PhoenixStorybook.Stories.VariationGroup

  # bare has no colours of its own (the caller paints it), so it is left out.
  @variants ~w(ghost outline tertiary destructive menu)
  @slots [~s(<.figma_icon name="download" />)]

  def function, do: &FirmowidWeb.DesignSystem.Components.IconButton.icon_button/1

  def imports, do: [{FirmowidWeb.DesignSystem.Components.FigmaIcon, figma_icon: 1}]

  def attributes do
    [
      %Attr{id: :size, type: :string},
      %Attr{id: :variant, type: :string, values: @variants},
      %Attr{id: :label, type: :string}
    ]
  end

  def variations do
    [
      %Variation{id: :default, attributes: %{label: "Pobierz PDF"}, slots: @slots},
      %VariationGroup{
        id: :variants,
        description: "Warianty",
        variations:
          for variant <- @variants do
            %Variation{
              id: String.to_atom(variant),
              attributes: %{label: "Pobierz PDF", variant: variant},
              slots: @slots
            }
          end
      },
      %Variation{
        id: :big,
        description: "Duży",
        attributes: %{label: "Pobierz PDF", size: "big"},
        slots: @slots
      }
    ]
  end
end
