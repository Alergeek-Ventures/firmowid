defmodule Storybook.Components.InputSelect do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  # A form field would replace the errors with its own, so the input gets id, name and value.
  # The value stays fixed: the chosen <option> sits inside the <select> that disabled changes,
  # and Doop decides that markup by one prop.
  @error ["Wybierz formę płatności."]
  @options [{"Przelew", "przelew"}, {"Gotówka", "gotowka"}, {"Karta", "karta"}]
  @input %{
    type: "select",
    id: "forma-platnosci",
    name: "forma_platnosci",
    label: "Forma płatności",
    options: @options,
    prompt: "Wybierz formę płatności",
    value: "przelew"
  }

  def function, do: &FirmowidUI.Components.Inputs.input/1

  def attributes do
    [
      %Attr{id: :disabled, type: :boolean},
      %Attr{id: :errors, type: :list, values: [[], @error]},
      %Attr{id: :label, type: :string}
    ]
  end

  def variations do
    [
      %Variation{id: :default, attributes: @input},
      %Variation{
        id: :error,
        description: "Z błędem",
        attributes: Map.merge(@input, %{id: "forma-platnosci-error", errors: @error})
      },
      %Variation{
        id: :disabled,
        description: "Wyłączone",
        attributes: Map.merge(@input, %{id: "forma-platnosci-disabled", disabled: true})
      }
    ]
  end
end
