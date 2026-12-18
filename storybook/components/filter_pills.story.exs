defmodule Storybook.Components.FilterPills do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  @slots [
    """
    <:pill patch="/faktury?status=nieoplacone" active>Nieopłacone</:pill>
    <:pill patch="/faktury?status=oplacone">Opłacone</:pill>
    <:pill patch="/faktury?status=po-terminie">Po terminie</:pill>
    """
  ]

  def function, do: &FirmowidWeb.DesignSystem.Components.Filters.filter_pills/1

  def attributes, do: [%Attr{id: :label, type: :string}]

  def variations do
    [
      %Variation{id: :default, attributes: %{label: "Filtry:"}, slots: @slots},
      %Variation{
        id: :icons,
        description: "Z ikonami",
        attributes: %{label: "Filtry:"},
        slots: [
          """
          <:pill active><Lucideicons.user /> Osoby prywatne</:pill>
          <:pill><Lucideicons.building_2 /> Firmy</:pill>
          """
        ]
      }
    ]
  end
end
