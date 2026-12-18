defmodule Storybook.Components.Tabs do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Variation

  def function, do: &FirmowidWeb.DesignSystem.Components.Tabs.tabs/1

  def variations do
    [
      %Variation{
        id: :default,
        attributes: %{label: "Widok faktur"},
        slots: [
          """
          <:tab patch="/faktury/sprzedaz" active>Sprzedaż</:tab>
          <:tab patch="/faktury/koszty">Koszty</:tab>
          <:tab patch="/faktury/szkice">Szkice</:tab>
          """
        ]
      }
    ]
  end
end
