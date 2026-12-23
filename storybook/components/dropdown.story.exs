defmodule Storybook.Components.Dropdown do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias FirmowidWeb.DesignSystem.Components.CoreComponents
  alias PhoenixStorybook.Stories.Variation

  @slots [
    """
    <:trigger>
      <span class="inline-flex size-8 items-center justify-center rounded-lg text-grey-700 transition hover:bg-grey-100">
        <span class="sr-only">Opcje rachunku mBank 4521</span>
        <.icon name="hero-ellipsis-horizontal" class="size-5" />
      </span>
    </:trigger>
    <div class="flex w-48 flex-col overflow-hidden rounded-lg border border-grey-200 bg-white py-1 text-sm font-medium text-grey-700 shadow-small">
      <button type="button" class="px-4 py-2 text-left hover:bg-grey-100">Połącz ponownie</button>
      <button type="button" class="px-4 py-2 text-left hover:bg-grey-100">Ustaw jako domyślny</button>
      <button type="button" class="px-4 py-2 text-left text-brick-700 hover:bg-grey-100">Usuń rachunek</button>
    </div>
    """
  ]

  def function, do: &CoreComponents.dropdown/1

  def imports, do: [{FirmowidUI.Components.Inputs, icon: 1}]

  # Doop cannot picture it open: the menu carries an inline `display: none` that only the
  # trigger's JS.toggle takes off, and no attribute or class outranks an inline style.
  def doop?, do: false

  def variations, do: [%Variation{id: :default, attributes: %{class: "inline-block"}, slots: @slots}]
end
