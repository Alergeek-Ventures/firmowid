defmodule Storybook.Components.FieldRow do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation
  alias PhoenixStorybook.Stories.VariationGroup

  def function, do: &FirmowidWeb.DesignSystem.Components.Fields.field_row/1

  def attributes, do: [%Attr{id: :layout, type: :string}, %Attr{id: :label, type: :string}]

  def variations do
    [
      %Variation{id: :default, attributes: %{label: "NIP"}, slots: ["123-456-32-18"]},
      %VariationGroup{
        id: :layouts,
        description: "Układy",
        variations:
          for layout <- ~w(stacked inline) do
            %Variation{
              id: String.to_atom(layout),
              attributes: %{label: "NIP", layout: layout},
              slots: ["123-456-32-18"]
            }
          end
      }
    ]
  end
end
