defmodule Storybook.Components.MonthPicker do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation
  alias PhoenixStorybook.Stories.VariationGroup

  # The calendar is AirDatepicker's, drawn by its hook; the trigger is what a page places.
  # `show_on_mobile` keeps it in a cell narrower than md, which otherwise hides it.
  @fixed %{selected_date: "2026-12-01", show_on_mobile: true}

  def function, do: &FirmowidWeb.DesignSystem.Components.MonthPicker.month_picker/1

  def attributes do
    [
      %Attr{id: :size, type: :string},
      %Attr{id: :variant, type: :string},
      %Attr{id: :disabled, type: :boolean},
      %Attr{id: :value, type: :string}
    ]
  end

  def variations do
    [
      %Variation{id: :default, attributes: Map.put(@fixed, :value, "Grudzień 2026")},
      %VariationGroup{
        id: :variants,
        description: "Warianty",
        variations: [
          %Variation{
            id: :outline,
            attributes: Map.merge(@fixed, %{value: "Grudzień 2026", variant: "outline"})
          },
          %Variation{
            id: :small,
            attributes: Map.merge(@fixed, %{value: "Grudzień 2026", size: "small"})
          },
          %Variation{
            id: :disabled,
            description: "Wyłączony",
            attributes: Map.merge(@fixed, %{value: "Grudzień 2026", disabled: true})
          }
        ]
      }
    ]
  end
end
