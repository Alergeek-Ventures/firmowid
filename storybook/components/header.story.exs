defmodule Storybook.Components.Header do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Variation

  def function, do: &FirmowidWeb.DesignSystem.Components.CoreComponents.header/1

  def imports, do: [{FirmowidUI.Components.Button, button: 1}]

  def variations do
    [
      %Variation{
        id: :default,
        slots: [
          """
          Faktury kosztowe
          <:subtitle>Faktury z KSeF i te dodane ręcznie, z ostatnich 30 dni.</:subtitle>
          <:actions><.button type="button" variant="tertiary" size="small">Dodaj fakturę</.button></:actions>
          """
        ]
      },
      %Variation{id: :title_only, description: "Sam tytuł", slots: ["Faktury kosztowe"]}
    ]
  end
end
