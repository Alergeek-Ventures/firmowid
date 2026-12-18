defmodule Storybook.Components.SegmentedControl do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Variation

  def function, do: &FirmowidWeb.DesignSystem.Components.Tabs.segmented_control/1

  def variations do
    [
      %Variation{
        id: :default,
        attributes: %{label: "Zakres kontrahentów"},
        slots: [
          """
          <:option patch="/kontrahenci" active>Aktywni</:option>
          <:option patch="/kontrahenci/archiwum">Zarchiwizowani</:option>
          """
        ]
      },
      %Variation{
        id: :buttons,
        description: "Przyciski",
        attributes: %{label: "Właściciel klucza API"},
        slots: [
          """
          <:option active>Osobisty</:option>
          <:option>Firmowy</:option>
          """
        ]
      }
    ]
  end
end
