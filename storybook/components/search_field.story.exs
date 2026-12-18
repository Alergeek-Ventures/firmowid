defmodule Storybook.Components.SearchField do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation
  alias PhoenixStorybook.Stories.VariationGroup

  def function, do: &FirmowidWeb.DesignSystem.Components.Fields.search_field/1

  def attributes, do: [%Attr{id: :size, type: :string}, %Attr{id: :placeholder, type: :string}]

  def variations do
    [
      %Variation{id: :default, attributes: %{name: "q", placeholder: "Szukaj kontrahenta"}},
      %VariationGroup{
        id: :sizes,
        description: "Rozmiary",
        variations:
          for size <- ~w(small medium big) do
            %Variation{
              id: String.to_atom(size),
              attributes: %{name: "q", placeholder: "Szukaj kontrahenta", size: size}
            }
          end
      }
    ]
  end
end
