defmodule Storybook.Components.Alert do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation
  alias PhoenixStorybook.Stories.VariationGroup

  def function, do: &FirmowidWeb.DesignSystem.Components.Alert.alert/1

  def attributes, do: [%Attr{id: :tone, type: :string}, %Attr{id: :title, type: :string}]

  def variations do
    [
      %Variation{
        id: :default,
        attributes: %{title: "Synchronizacja z KSeF trwa"},
        slots: ["Nowe faktury pojawią się na liście w ciągu kilku minut."]
      },
      %VariationGroup{
        id: :tones,
        description: "Tony",
        variations: [
          %Variation{
            id: :success,
            attributes: %{tone: "success", title: "Połączono z bankiem"},
            slots: ["Transakcje z ostatnich 90 dni są już na liście."]
          },
          %Variation{
            id: :danger,
            attributes: %{tone: "danger", title: "Nie udało się wysłać faktury do KSeF"},
            slots: ["Sprawdź numer NIP nabywcy i spróbuj ponownie."]
          }
        ]
      }
    ]
  end
end
