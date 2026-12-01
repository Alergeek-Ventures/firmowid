defmodule Firmowid.PolishSort do
  @moduledoc """
  Sort keys that order text alphabetically in Polish.

  Byte order puts every capital before every lowercase letter and Polish letters after "z", so
  "Łotwa" lands after "Włochy". The key ignores case and puts each Polish letter right after its
  base letter.
  """

  @polish_letters %{
    "ą" => "a~",
    "ć" => "c~",
    "ę" => "e~",
    "ł" => "l~",
    "ń" => "n~",
    "ó" => "o~",
    "ś" => "s~",
    "ź" => "z~",
    "ż" => "z~~"
  }

  @doc "Returns a key for `Enum.sort_by/2` that orders the text alphabetically in Polish."
  @spec key(String.t()) :: String.t()
  def key(text) do
    text
    |> String.downcase()
    |> String.graphemes()
    |> Enum.map_join(&Map.get(@polish_letters, &1, &1))
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
  end
end
