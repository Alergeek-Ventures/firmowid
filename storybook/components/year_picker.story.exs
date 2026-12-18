defmodule Storybook.Components.YearPicker do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  # The year list is AirDatepicker's, drawn by its hook; the trigger is what a page places.
  def function, do: &FirmowidWeb.DesignSystem.Components.YearPicker.year_picker/1

  def attributes do
    [
      %Attr{id: :size, type: :string},
      %Attr{id: :variant, type: :string},
      %Attr{id: :disabled, type: :boolean}
    ]
  end

  def variations do
    [
      %Variation{id: :default, attributes: %{selected_year: 2026}},
      %Variation{
        id: :tertiary,
        description: "Wypełniony",
        attributes: %{selected_year: 2026, variant: "tertiary", size: "big"}
      }
    ]
  end
end
