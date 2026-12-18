defmodule Storybook.Components.SimpleForm do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Variation

  # Doop renders the inner block without the form the component lets (:let), so the fields take
  # their own form fields.
  @slots [
    """
    <.input field={Phoenix.Component.to_form(%{"nazwa" => "Pracownia Kowal sp. z o.o."}, as: :firma)[:nazwa]} label="Nazwa firmy" />
    <.input field={Phoenix.Component.to_form(%{"nip" => "123-456-32-18"}, as: :firma)[:nip]} label="NIP" />
    <:actions>
      <.button type="submit">Zapisz</.button>
    </:actions>
    """
  ]

  def function, do: &FirmowidWeb.DesignSystem.Components.CoreComponents.simple_form/1

  def imports, do: [{FirmowidUI.Components.Inputs, input: 1}, {FirmowidUI.Components.Button, button: 1}]

  def variations do
    [
      %Variation{
        id: :default,
        attributes: %{for: {:eval, ~s|Phoenix.Component.to_form(%{}, as: :firma)|}},
        slots: @slots
      }
    ]
  end
end
