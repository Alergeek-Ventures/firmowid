defmodule Storybook.Components.Card do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias FirmowidWeb.DesignSystem.Components.Card
  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  @slots [
    """
    <.card_header>
      Dane firmy
      <:actions>
        <.button type="button" variant="outline" size="small">Edytuj</.button>
      </:actions>
    </.card_header>
    <.field_row label="NIP" layout="inline">123-456-32-18</.field_row>
    """
  ]

  def function, do: &Card.card/1

  def imports do
    [
      {Card, card_header: 1},
      {FirmowidWeb.DesignSystem.Components.Fields, field_row: 1},
      {FirmowidUI.Components.Button, button: 1}
    ]
  end

  def attributes, do: [%Attr{id: :dimmed, type: :boolean}]

  def variations do
    [
      %Variation{id: :default, slots: @slots},
      %Variation{
        id: :dimmed,
        description: "Przygaszona",
        attributes: %{dimmed: true},
        slots: @slots
      }
    ]
  end
end
