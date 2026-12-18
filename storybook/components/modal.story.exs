defmodule Storybook.Components.Modal do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Variation

  @slots [
    """
    <:header>
      <h2 class="text-xl/tight font-semibold text-grey-900">Usunąć fakturę FV/12/2026?</h2>
      <p class="mt-1 text-sm text-grey-600">Faktura nie trafiła jeszcze do KSeF.</p>
    </:header>
    <p class="text-grey-800">
      Usunięta faktura zniknie z listy i z zestawienia za grudzień. Numer FV/12/2026 będzie można nadać ponownie.
    </p>
    <div class="mt-8 flex justify-end gap-3">
      <.button type="button" variant="outline">Anuluj</.button>
      <.button type="button" variant="destructive">Usuń fakturę</.button>
    </div>
    """
  ]

  def function, do: &FirmowidWeb.DesignSystem.Components.CoreComponents.modal/1

  def imports, do: [{FirmowidUI.Components.Button, button: 1}]

  # Doop cannot picture it: the root and the dialog carry `hidden`, which only show_modal/2's
  # JS takes off (`show` runs it on mount), and no attribute reaches the root's classes. Open,
  # it is a fixed full-screen backdrop, not a box that fits a cell.
  def doop?, do: false

  def template do
    """
    <div psb-code-hidden>
      <button
        type="button"
        class="cursor-pointer rounded-sm border border-grey-300 px-4 py-2 text-sm"
        phx-click={FirmowidWeb.DesignSystem.Components.CoreComponents.show_modal(":variation_id")}
      >
        Otwórz okno
      </button>
      <.psb-variation/>
    </div>
    """
  end

  def variations do
    [
      %Variation{id: :default, slots: @slots},
      %Variation{id: :large, description: "Duży", attributes: %{size: "large"}, slots: @slots}
    ]
  end
end
