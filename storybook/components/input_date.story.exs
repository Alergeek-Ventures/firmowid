defmodule Storybook.Components.InputDate do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  # The input's text-like types share one tree; a date shows the browser's own date field. A form
  # field would replace the errors with its own, so the input gets id, name and value. The value
  # stays fixed, as a date input shows nothing for text that is no date.
  @error ["Data sprzedaży nie może być późniejsza niż data wystawienia."]
  @input %{
    type: "date",
    id: "data-sprzedazy",
    name: "data_sprzedazy",
    label: "Data sprzedaży",
    value: "2026-12-18"
  }

  def function, do: &FirmowidUI.Components.Inputs.input/1

  def attributes do
    [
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
        attributes: Map.merge(@input, %{id: "data-sprzedazy-error", errors: @error})
      }
    ]
  end
end
