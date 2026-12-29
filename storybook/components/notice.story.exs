defmodule Storybook.Components.Notice do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  def function, do: &FirmowidWeb.DesignSystem.Components.Notice.notice/1

  def attributes,
    do: [
      %Attr{id: :id, type: :string},
      %Attr{id: :kind, type: :atom, values: [:success, :error, :info]},
      %Attr{id: :title, type: :string},
      %Attr{id: :body, type: :string},
      %Attr{id: :dismiss, type: :string},
      %Attr{id: :action_label, type: :string},
      %Attr{id: :action_event, type: :string}
    ]

  def variations do
    [
      %Variation{
        id: :error,
        description: "Błąd, który zostaje, dopóki trwa",
        attributes: %{
          kind: :error,
          body: "Plik jest za duży, bo mBank przyjmuje do 10 kB. Odznacz część przelewów."
        }
      },
      %Variation{
        id: :success,
        attributes: %{kind: :success, body: "Połączono z bankiem.", dismiss: "zamknij"}
      },
      %Variation{
        id: :info,
        description: "Informacja z akcją",
        attributes: %{
          kind: :info,
          body: "Sprawdzamy NIP w rejestrach.",
          action_label: "Edytuj",
          action_event: "edytuj"
        }
      }
    ]
  end
end
