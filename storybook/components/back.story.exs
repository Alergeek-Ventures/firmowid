defmodule Storybook.Components.Back do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  def function, do: &FirmowidWeb.DesignSystem.Components.CoreComponents.back/1

  def attributes do
    [
      %Attr{id: :icon_only, type: :boolean},
      %Attr{id: :variant, type: :string, values: ~w(disc quiet)}
    ]
  end

  def variations do
    [
      %Variation{id: :default, attributes: %{navigate: "/faktury"}, slots: ["Faktury"]},
      %Variation{
        id: :gettext,
        description: "Domyślna etykieta",
        attributes: %{navigate: "/faktury"}
      },
      %Variation{
        id: :quiet,
        description: "Mała, nad tytułem strony",
        attributes: %{navigate: "/faktury", variant: "quiet"},
        slots: ["Faktury"]
      },
      %Variation{
        id: :icon_only,
        description: "Sama ikona",
        attributes: %{navigate: "/faktury", icon_only: true, aria_label: "Wróć do faktur"}
      }
    ]
  end
end
