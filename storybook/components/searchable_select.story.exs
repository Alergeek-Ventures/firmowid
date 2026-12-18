defmodule Storybook.Components.SearchableSelect do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  # A function component whose hook opens the list; Doop shows it closed, as it first renders.
  @options [
    {"Unia Europejska", [{"Czechy", "CZ"}, {"Litwa", "LT"}, {"Łotwa", "LV"}, {"Niemcy", "DE"}, {"Polska", "PL"}]},
    {"Pozostałe kraje", [{"Norwegia", "NO"}, {"Szwajcaria", "CH"}, {"Wielka Brytania", "GB"}]}
  ]

  # The other variations share the page with the default, so each gets its own field id.
  defp field(value, id), do: {:eval, ~s|Phoenix.Component.to_form(%{"kraj" => "#{value}"}, id: "#{id}")[:kraj]|}

  def function, do: &FirmowidWeb.DesignSystem.Components.SearchableSelect.searchable_select/1

  def attributes, do: [%Attr{id: :prompt, type: :string}]

  def variations do
    [
      %Variation{
        id: :default,
        attributes: %{
          field: field("", "kontrahent"),
          options: @options,
          prompt: "Wybierz kraj kontrahenta"
        }
      },
      %Variation{
        id: :chosen,
        description: "Z wybranym krajem",
        attributes: %{
          field: field("DE", "kontrahent-chosen"),
          options: @options,
          prompt: "Wybierz kraj kontrahenta"
        }
      }
    ]
  end
end
