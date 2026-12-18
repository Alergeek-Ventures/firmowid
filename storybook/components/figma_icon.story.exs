defmodule Storybook.Components.FigmaIcon do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation
  alias PhoenixStorybook.Stories.VariationGroup

  def function, do: &FirmowidWeb.DesignSystem.Components.FigmaIcon.figma_icon/1

  def attributes, do: [%Attr{id: :name, type: :string}]

  def variations do
    [
      %Variation{id: :default, attributes: %{name: "faktury", class: "size-6"}},
      %VariationGroup{
        id: :sizes,
        description: "Rozmiary (16, 18, 20 i 24 px)",
        variations:
          for size <- ~w(4 4.5 5 6) do
            %Variation{
              id: String.to_atom("size_" <> String.replace(size, ".", "_")),
              attributes: %{name: "faktury", class: "size-" <> size}
            }
          end
      }
    ]
  end
end
