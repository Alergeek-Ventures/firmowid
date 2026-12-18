defmodule Storybook.Components.InputCheckbox do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  # A form field would replace the errors with its own, so the input gets id and name.
  @error ["Zaakceptuj regulamin, aby założyć konto."]
  @input %{
    type: "checkbox",
    id: "regulamin",
    name: "regulamin",
    label: "Akceptuję regulamin usługi",
    checked: false
  }

  def function, do: &FirmowidUI.Components.Inputs.input/1

  def attributes do
    [
      %Attr{id: :disabled, type: :boolean},
      %Attr{id: :checked, type: :boolean},
      %Attr{id: :errors, type: :list, values: [[], @error]},
      %Attr{id: :label, type: :string}
    ]
  end

  def variations do
    [
      %Variation{id: :default, attributes: @input},
      %Variation{
        id: :checked,
        description: "Zaznaczone",
        attributes: %{@input | id: "regulamin-checked", checked: true}
      },
      %Variation{
        id: :error,
        description: "Z błędem",
        attributes: Map.merge(@input, %{id: "regulamin-error", errors: @error})
      },
      %Variation{
        id: :disabled,
        description: "Wyłączone",
        attributes: Map.merge(@input, %{id: "regulamin-disabled", checked: true, disabled: true})
      }
    ]
  end
end
