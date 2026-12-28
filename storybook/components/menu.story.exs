defmodule Storybook.Components.Menu do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias FirmowidWeb.DesignSystem.Components.Menu
  alias PhoenixStorybook.Stories.Variation

  @slots [
    """
    <.menu_item patch="/faktury/FV-2026-12-014/edytuj">Edytuj</.menu_item>
    <.menu_item>Pobierz PDF</.menu_item>
    <.menu_item tone="danger">Usuń fakturę</.menu_item>
    """
  ]

  def function, do: &Menu.menu/1

  def imports, do: [{Menu, menu_item: 1}]

  def variations do
    [
      %Variation{
        id: :default,
        attributes: %{id: "invoice-menu", label: "Akcje faktury"},
        slots: @slots
      },
      %Variation{
        id: :tertiary_big,
        attributes: %{
          id: "toolbar-menu",
          label: "Więcej",
          trigger_variant: "tertiary",
          trigger_size: "big"
        },
        slots: @slots
      },
      %Variation{
        id: :with_text,
        attributes: %{
          id: "payout-menu",
          label: "Wypłaty",
          trigger_text: "Wypłaty",
          trigger_size: "big"
        },
        slots: @slots
      }
    ]
  end
end
