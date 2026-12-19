defmodule Storybook.Components.LinkText do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  # Pages render it as <.link kind="text">, which checks the target and calls link_text/1.
  def function, do: &FirmowidUI.Components.Link.link_text/1

  def attributes, do: [%Attr{id: :size, type: :string}]

  def variations do
    [
      %Variation{id: :default, attributes: %{href: "#"}, slots: ["Zobacz plan"]},
      %Variation{
        id: :small,
        description: "Mały",
        attributes: %{href: "#", size: "small"},
        slots: ["Zobacz plan"]
      }
    ]
  end
end
