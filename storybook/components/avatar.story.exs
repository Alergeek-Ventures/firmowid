defmodule Storybook.Components.Avatar do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias FirmowidWeb.DesignSystem.Components.CoreComponents
  alias PhoenixStorybook.Stories.Variation

  def function, do: &CoreComponents.avatar/1

  def imports, do: [{CoreComponents, avatar_fallback: 1}]

  def variations do
    [
      %Variation{
        id: :default,
        attributes: %{class: "size-10"},
        slots: [
          ~s(<.avatar_fallback class="text-sm font-medium text-grey-700">JK</.avatar_fallback>)
        ]
      },
      %Variation{
        id: :small,
        description: "Mały (32 px)",
        attributes: %{class: "size-8"},
        slots: [
          ~s(<.avatar_fallback class="text-xs font-medium text-grey-700">JK</.avatar_fallback>)
        ]
      }
    ]
  end
end
