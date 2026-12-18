defmodule Storybook.Components.Popover do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Variation

  # The Popover hook places the panel under its trigger and shows it; statically it is hidden
  # and absolute. `relative` and `inline-block` come after `absolute` and `hidden` in the
  # stylesheet, so the class shows it open in the flow, as a designer composes it.
  @open "relative inline-block"

  @slots [
    """
    <div role="menu" class="flex w-60 flex-col rounded-sm border border-grey-200 bg-white p-1 shadow-small">
      <.menu_item>Duplikuj fakturę</.menu_item>
      <.menu_item>Pobierz PDF</.menu_item>
      <.menu_item description="Nabywca dostanie fakturę na adres z karty kontrahenta.">
        Wyślij e-mailem
      </.menu_item>
      <.menu_item tone="danger">Usuń fakturę</.menu_item>
    </div>
    """
  ]

  def function, do: &FirmowidWeb.DesignSystem.Components.CoreComponents.popover/1

  def imports, do: [{FirmowidWeb.DesignSystem.Components.Menu, menu_item: 1}]

  # The placement and strategy only steer the hook, so Doop's static picture offers no prop.
  def attributes, do: []

  def variations do
    [
      %Variation{
        id: :default,
        description: "Otwarty",
        attributes: %{
          id: "akcje-faktury",
          reference_id: "akcje-faktury-trigger",
          placement: "bottom-start",
          class: @open
        },
        slots: @slots
      },
      # Storybook only: closed, opened by its trigger through the Popover hook.
      %Variation{
        id: :interactive,
        description: "Otwierany przyciskiem",
        attributes: %{reference_id: "akcje-faktury-przycisk", placement: "bottom-start"},
        slots: @slots,
        template: """
        <div class="pb-72">
          <button
            id="akcje-faktury-przycisk"
            type="button"
            class="cursor-pointer rounded-sm border border-grey-300 px-4 py-2 text-sm"
            phx-click={FirmowidWeb.DesignSystem.Components.CoreComponents.show_popover(":variation_id")}
          >
            Akcje
          </button>
          <.psb-variation/>
        </div>
        """
      }
    ]
  end
end
