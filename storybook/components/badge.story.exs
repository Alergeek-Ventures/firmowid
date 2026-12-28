defmodule Storybook.Components.Badge do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation
  alias PhoenixStorybook.Stories.VariationGroup

  def function, do: &FirmowidWeb.DesignSystem.Components.Badge.badge/1

  def attributes, do: [%Attr{id: :tone, type: :string}]

  def variations do
    [
      %Variation{id: :default, slots: ["szkic"]},
      %VariationGroup{
        id: :tones,
        description: "Tony",
        variations:
          for {tone, label} <- [
                {"neutral", "szkic"},
                {"success", "opłacona"},
                {"partial", "częściowo"},
                {"danger", "po terminie"},
                {"cost", "koszt"},
                {"sales", "sprzedaż"}
              ] do
            %Variation{id: String.to_atom(tone), attributes: %{tone: tone}, slots: [label]}
          end
      }
    ]
  end
end
