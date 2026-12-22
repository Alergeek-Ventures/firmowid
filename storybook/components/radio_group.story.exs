defmodule Storybook.Components.RadioGroup do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Variation

  @slots [
    """
    <:radio value="miesiecznie">Co miesiąc</:radio>
    <:radio value="kwartalnie">Co kwartał</:radio>
    <:radio value="rocznie">Raz w roku</:radio>
    """
  ]

  # The other variations share the page with the default, so each gets its own field id.
  defp field(value, id \\ "okres"),
    do: {:eval, ~s|Phoenix.Component.to_form(%{"okres" => "#{value}"}, id: "#{id}")[:okres]|}

  def function, do: &FirmowidWeb.DesignSystem.Components.CoreComponents.radio_group/1

  def variations do
    [
      %Variation{id: :default, attributes: %{field: field("kwartalnie")}, slots: @slots},
      %Variation{
        id: :big,
        description: "Duży, np. rodzaj faktury",
        attributes: %{field: field("miesiecznie", "okres-big"), size: "big"},
        slots: @slots
      },
      %Variation{
        id: :icons,
        description: "Z ikonami, np. firma i osoba",
        attributes: %{field: field("firma", "okres-icons")},
        slots: [
          """
          <:radio value="firma" icon="company">Firma</:radio>
          <:radio value="osoba" icon="user">Osoba prywatna</:radio>
          """
        ]
      },
      %Variation{
        id: :none,
        description: "Nic nie wybrano",
        attributes: %{field: field("", "okres-none")},
        slots: @slots
      }
    ]
  end
end
