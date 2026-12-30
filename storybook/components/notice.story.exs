defmodule Storybook.Components.Notice do
  @moduledoc false
  use PhoenixStorybook.Story, :component

  alias PhoenixStorybook.Stories.Attr
  alias PhoenixStorybook.Stories.Variation

  def function, do: &FirmowidWeb.DesignSystem.Components.Notice.notice/1

  # Only what a designer picks in Doop: an optional text would be a prop that always shows.
  def attributes, do: [%Attr{id: :kind, type: :atom, values: [:success, :error, :info]}, %Attr{id: :body, type: :string}]

  def variations do
    [
      %Variation{
        id: :default,
        description: "Błąd, który zostaje, dopóki trwa",
        attributes: %{
          id: "notice",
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
