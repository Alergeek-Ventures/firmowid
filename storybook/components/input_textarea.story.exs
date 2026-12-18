defmodule Storybook.Components.InputTextarea do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  # A form field would replace the errors with its own, so the input gets id, name and value.
  @error ["Uwagi mogą mieć najwyżej 500 znaków."]
  @input %{
    type: "textarea",
    id: "uwagi",
    name: "uwagi",
    label: "Uwagi do faktury",
    value: "Płatność w dwóch ratach, druga do 31 stycznia.",
    placeholder: "Np. numer zamówienia albo warunki płatności",
    rows: "3"
  }

  def function, do: &FirmowidUI.Components.Inputs.input/1

  def attributes do
    [
      %Attr{id: :disabled, type: :boolean},
      %Attr{id: :errors, type: :list, values: [[], @error]},
      %Attr{id: :label, type: :string},
      %Attr{id: :value, type: :string},
      %Attr{id: :placeholder, type: :string}
    ]
  end

  def variations do
    [
      %Variation{id: :default, attributes: @input},
      %Variation{
        id: :empty,
        description: "Puste, z podpowiedzią",
        attributes: %{@input | id: "uwagi-empty", value: ""}
      },
      %Variation{
        id: :error,
        description: "Z błędem",
        attributes: Map.merge(@input, %{id: "uwagi-error", errors: @error})
      },
      %Variation{
        id: :disabled,
        description: "Wyłączone",
        attributes: Map.merge(@input, %{id: "uwagi-disabled", disabled: true})
      }
    ]
  end
end
