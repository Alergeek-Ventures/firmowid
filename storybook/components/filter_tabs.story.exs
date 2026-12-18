defmodule Storybook.Components.FilterTabs do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Variation

  def function, do: &FirmowidWeb.DesignSystem.Components.Filters.filter_tabs/1

  def variations do
    [
      %Variation{
        id: :default,
        attributes: %{label: "Zakres faktur"},
        slots: [
          """
          <:tab patch="/faktury" active>Wszystkie</:tab>
          <:tab patch="/faktury/do-zaplaty" count={3}>Do zapłaty</:tab>
          <:tab patch="/faktury/archiwum">Archiwum</:tab>
          """
        ]
      }
    ]
  end
end
