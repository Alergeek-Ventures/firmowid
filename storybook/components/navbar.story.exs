defmodule Storybook.Components.Navbar do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias FirmowidWeb.DesignSystem.Components.CoreComponents
  alias PhoenixStorybook.Stories.Variation

  def function, do: &CoreComponents.navbar/1

  def imports, do: [{CoreComponents, navbar_logo: 1}]

  def variations do
    [
      %Variation{
        id: :default,
        attributes: %{class: "py-4"},
        slots: [~s(<.navbar_logo navigate="/" />)]
      }
    ]
  end
end
