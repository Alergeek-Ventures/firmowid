defmodule Storybook.Components.PageActions do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Variation

  def function, do: &FirmowidWeb.DesignSystem.Components.PageActions.page_actions/1

  def imports, do: [{FirmowidUI.Components.Button, button: 1}]

  # Below md (a phone-width check, --width 390) the actions float as a FAB fixed to the viewport's corner,
  # outside any static frame, and several of them hide behind a "+" until it is tapped.
  def doop?, do: false

  def variations do
    [
      %Variation{
        id: :default,
        attributes: %{label: "Dodaj fakturę"},
        slots: [
          """
          <:action>
            <.button type="button" variant="outline" data-fab>
              <Lucideicons.upload /> <span class="max-md:sr-only">Wgraj fakturę</span>
            </.button>
          </:action>
          <:action>
            <.button type="button" variant="special" data-fab>
              <Lucideicons.plus /> <span class="max-md:sr-only">Wystaw fakturę</span>
            </.button>
          </:action>
          """
        ]
      },
      %Variation{
        id: :single,
        description: "Jedna akcja",
        slots: [
          """
          <:action>
            <.button type="button" variant="special" data-fab>
              <Lucideicons.plus /> <span class="max-md:sr-only">Dodaj kontrahenta</span>
            </.button>
          </:action>
          """
        ]
      }
    ]
  end
end
