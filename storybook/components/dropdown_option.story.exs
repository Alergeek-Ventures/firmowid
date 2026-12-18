defmodule Storybook.Components.DropdownOption do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  def function, do: &FirmowidWeb.DesignSystem.Components.Menu.dropdown_option/1

  def attributes, do: [%Attr{id: :selected, type: :boolean}]

  def variations do
    [
      %Variation{id: :default, attributes: %{selected: false}, slots: ["Przelew, 14 dni"]},
      %Variation{
        id: :selected,
        description: "Wybrana",
        attributes: %{selected: true},
        slots: ["Przelew, 14 dni"]
      }
    ]
  end
end
