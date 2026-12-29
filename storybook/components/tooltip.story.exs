defmodule Storybook.Components.Tooltip do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Variation

  @trigger [
    ~s(<span class="text-sm text-brick-800 underline decoration-brick-300 decoration-1 underline-offset-4 transition-colors duration-100 ease-out hover:decoration-brick-800">Kasowy PIT</span>)
  ]

  def function, do: &FirmowidWeb.DesignSystem.Components.Tooltip.tooltip/1

  # Doop cannot picture it: the bubble is Tippy's, built by the Tippy hook on hover from the
  # data-tippy-* attributes; the markup holds only the trigger, and the text only in an attribute.
  def doop?, do: false

  def template, do: ~s(<div class="p-16"><.psb-variation/></div>)

  def variations do
    [
      %Variation{
        id: :default,
        description: "Najedź, aby pokazać",
        attributes: %{text: "Podatek płacisz od faktur zapłaconych w danym miesiącu."},
        slots: @trigger
      },
      %Variation{
        id: :list,
        description: "Lista, po jednej pozycji w wierszu",
        attributes: %{text: "Numer konta\nNazwa odbiorcy\nData wypłaty"},
        slots: @trigger
      },
      %Variation{
        id: :title,
        description: "Z tytułem",
        attributes: %{
          title: "Metoda kasowa",
          text: "Podatek płacisz od faktur zapłaconych w danym miesiącu."
        },
        slots: @trigger
      },
      %Variation{
        id: :hint,
        description: "Podpowiedź ze strzałką",
        attributes: %{
          variant: "hint",
          placement: "bottom",
          text: "Podatek płacisz od faktur zapłaconych w danym miesiącu."
        },
        slots: @trigger
      }
    ]
  end
end
