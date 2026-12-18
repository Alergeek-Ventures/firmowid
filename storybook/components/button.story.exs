defmodule Storybook.Components.Button do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation
  alias PhoenixStorybook.Stories.VariationGroup

  @variants ~w(special primary tertiary secondary outline ghost link destructive success)

  def function, do: &FirmowidUI.Components.Button.button/1

  def attributes do
    [
      %Attr{id: :size, type: :string},
      %Attr{id: :variant, type: :string, values: @variants},
      %Attr{
        id: :accent,
        type: :string,
        values: ~w(rust teal),
        default: "rust",
        doc: "Colourway of the primary and tertiary variants."
      }
    ]
  end

  def variations do
    [
      %Variation{id: :default, attributes: %{type: "button"}, slots: ["Zapisz"]},
      %VariationGroup{
        id: :variants,
        description: "Warianty",
        variations:
          for variant <- @variants do
            %Variation{
              id: String.to_atom(variant),
              attributes: %{type: "button", variant: variant},
              slots: ["Zapisz"]
            }
          end
      },
      %VariationGroup{
        id: :teal,
        description: "Akcent teal",
        variations:
          for variant <- ~w(primary tertiary) do
            %Variation{
              id: String.to_atom(variant),
              attributes: %{type: "button", variant: variant, accent: "teal"},
              slots: ["Zapisz"]
            }
          end
      },
      %VariationGroup{
        id: :small,
        description: "Mały",
        variations:
          for variant <- ~w(primary outline ghost) do
            %Variation{
              id: String.to_atom(variant),
              attributes: %{type: "button", variant: variant, size: "small"},
              slots: ["Zapisz"]
            }
          end
      }
    ]
  end
end
