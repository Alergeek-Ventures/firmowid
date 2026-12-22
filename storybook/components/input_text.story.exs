defmodule Storybook.Components.InputText do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  # The input renders a different tree per type, so each type the app uses has its own story.
  # A form field would replace the errors with its own, so the input gets id, name and value.
  @error ["Podaj poprawny NIP."]
  @input %{
    type: "text",
    id: "nip",
    name: "nip",
    label: "NIP",
    value: "123-456-32-18",
    placeholder: "np. 123-456-32-18"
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
        attributes: %{@input | id: "nip-empty", value: ""}
      },
      %Variation{
        id: :error,
        description: "Z błędem",
        attributes: Map.merge(@input, %{id: "nip-error", value: "123-456", errors: @error})
      },
      %Variation{
        id: :reserve_error,
        description: "Ze stałym miejscem na błąd",
        attributes: Map.merge(@input, %{id: "nip-reserve-error", reserve_error: true})
      },
      %Variation{
        id: :disabled,
        description: "Wyłączone",
        attributes: Map.merge(@input, %{id: "nip-disabled", disabled: true})
      }
    ]
  end
end
