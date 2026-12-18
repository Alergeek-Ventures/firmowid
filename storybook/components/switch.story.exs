defmodule Storybook.Components.Switch do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation
  alias PhoenixStorybook.Stories.VariationGroup

  @field {:eval, ~s|Phoenix.Component.to_form(%{"powiadomienia" => true})[:powiadomienia]|}

  # The other variations share the page with the default, so each gets its own input id.
  defp field(id), do: {:eval, ~s|Phoenix.Component.to_form(%{"powiadomienia" => true}, id: "#{id}")[:powiadomienia]|}

  def function, do: &FirmowidWeb.DesignSystem.Components.CoreComponents.switch/1

  def attributes do
    [
      %Attr{id: :color, type: :string},
      %Attr{id: :disabled, type: :boolean},
      %Attr{id: :label, type: :string}
    ]
  end

  def variations do
    [
      %Variation{id: :default, attributes: %{field: @field, label: "Powiadomienia e-mail"}},
      %VariationGroup{
        id: :colors,
        description: "Kolory",
        variations:
          for color <- ~w(rust teal black) do
            %Variation{
              id: String.to_atom(color),
              attributes: %{field: field(color), label: "Powiadomienia e-mail", color: color}
            }
          end
      },
      %Variation{
        id: :disabled,
        description: "Wyłączony",
        attributes: %{field: field("disabled"), label: "Powiadomienia e-mail", disabled: true}
      }
    ]
  end
end
