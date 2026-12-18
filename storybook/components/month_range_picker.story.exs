defmodule Storybook.Components.MonthRangePicker do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  # The AirDatepicker hook writes a selected range into the input; before it runs the trigger
  # shows `label` as the placeholder, which is what Doop pictures.
  @fixed %{id: "okres-analizy", selected: nil, clear_label: "Cały rok"}

  def function, do: &FirmowidWeb.DesignSystem.Components.MonthPicker.month_range_picker/1

  def attributes do
    [
      %Attr{id: :size, type: :string},
      %Attr{id: :variant, type: :string},
      %Attr{id: :label, type: :string}
    ]
  end

  def variations do
    [
      %Variation{id: :default, attributes: Map.put(@fixed, :label, "Wybierz okres")},
      %Variation{
        id: :selected,
        description: "Wybrany zakres",
        attributes: %{
          id: "okres-analizy-wybrany",
          selected: {:eval, "{~D[2026-01-01], ~D[2026-03-01]}"},
          clear_label: "Cały rok",
          label: "Wybierz okres"
        }
      }
    ]
  end
end
