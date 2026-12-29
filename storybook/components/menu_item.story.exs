defmodule Storybook.Components.MenuItem do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  def function, do: &FirmowidWeb.DesignSystem.Components.Menu.menu_item/1

  def imports, do: [{FirmowidWeb.DesignSystem.Components.Badge, [badge: 1]}]

  def attributes, do: [%Attr{id: :tone, type: :string}]

  def variations do
    [
      %Variation{id: :default, slots: ["Pobierz PDF"]},
      %Variation{
        id: :danger,
        description: "Niszcząca",
        attributes: %{tone: "danger"},
        slots: ["Usuń fakturę"]
      },
      %Variation{
        id: :description,
        description: "Z opisem",
        attributes: %{description: "Zapisze fakturę jako szkic do dokończenia później."},
        slots: ["Zapisz szkic"]
      },
      %Variation{
        id: :badge,
        description: "Z etykietą, ciemniejszą na najechaniu",
        slots: ["Paczka przelewów <.badge>BETA</.badge>"]
      }
    ]
  end
end
