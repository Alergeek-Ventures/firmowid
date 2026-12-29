defmodule Firmowid.Core.LegalForm do
  @moduledoc """
  The legal form a company name ends in, and its statutory abbreviation: `sp. z o.o.` (art. 160 § 1 of the
  Commercial Companies Code), `S.A.` (art. 305 § 2), `P.S.A.` (art. 300^4), `sp.j.` (art. 24 § 2), `sp.p.` (art. 90 § 2),
  `sp.k.` (art. 104 § 2), `S.K.A.` (art. 127 § 2) and the customary `s.c.` of a civil partnership, which has none by statute.

  A name may end in several forms (`sp. z o.o. sp.k.`) and in a note on the company's state (`w likwidacji`), which
  stands after the forms and is written in lower case, as the abbreviations are, whatever the case it was found in. Only the end of a name is read, so a word of the name that looks like a form is safe.
  """

  # Each form with its abbreviation and the spellings read as it: the full name and the abbreviation in any case, with
  # the dots and spaces left out or not. A form of letters only (`P.S.A.`, `S.K.A.`, `S.A.`, `s.c.`) is read only with
  # its dots, or the last word of a name such as "Akademia Psa" would be taken for one; the one exception is `SA` written
  # in capitals, as registers give it. The order matters: a form that ends like another comes before it.
  @forms [
    {"S.K.A.", ~S"spółka\s+komandytowo\s*-?\s*akcyjna|s\.\s*k\.\s*a\.?"},
    {"P.S.A.", ~S"prosta\s+spółka\s+akcyjna|p\.\s*s\.\s*a\.?"},
    {"S.A.", ~S"spółka\s+akcyjna|s\.\s*a\.?|(?-i:SA)"},
    {"sp. z o.o.", ~S"spółka\s+z\s+ograniczoną\s+odpowiedzialnością|sp\.?\s*z\s*o\.?\s*o\.?"},
    {"sp.j.", ~S"spółka\s+jawna|sp\.?\s*j\.?"},
    {"sp.p.", ~S"spółka\s+partnerska|sp\.?\s*p\.?"},
    {"sp.k.", ~S"spółka\s+komandytowa|sp\.?\s*k\.?"},
    {"s.c.", ~S"spółka\s+cywilna|s\.\s*c\.?"}
  ]

  @note ~S"\s+w\s+(?:likwidacji|upadłości(?:\s+likwidacyjnej)?|restrukturyzacji|organizacji)"

  # What the card splits off a name: the full names, the statutory abbreviations and the spaced ones of old names.
  @known ~S"spółka z ograniczoną odpowiedzialnością|spółka komandytowo-akcyjna|prosta spółka akcyjna|spółka akcyjna|" <>
           ~S"spółka jawna|spółka partnerska|spółka komandytowa|spółka cywilna|sp\. z o\.o\.|p\.s\.a\.|s\.k\.a\.|" <>
           ~S"s\.a\.|sp\.j\.|sp\. j\.|sp\.p\.|sp\.k\.|sp\. k\.|s\.c\."

  # The patterns are compiled where they are used: a compiled pattern cannot be kept in a module attribute.
  # sobelow_skip ["DOS.Regex"]
  # The patterns are built from the module's own constants (@forms, @note, @known), never from input.
  defp tails,
    do: for({abbreviation, spellings} <- @forms, do: {abbreviation, Regex.compile!("\\s+(?:" <> spellings <> ")$", "iu")})

  # sobelow_skip ["DOS.Regex"]
  # Built from the module's own constant, not from input.
  defp note_tail, do: Regex.compile!(@note <> "$", "iu")

  # sobelow_skip ["DOS.Regex"]
  # Built from the module's own constants, not from input.
  defp known_tail,
    do: Regex.compile!("\\s+((?:" <> @known <> ")(?:\\s+(?:" <> @known <> "))*(?:" <> @note <> ")?)$", "iu")

  @doc """
  Writes the legal forms a name ends in as their abbreviations, whatever the case and the spelling, and a note such as
  `W LIKWIDACJI` after them in lower case (`w likwidacji`). The rest of the name keeps its case.
  """
  @spec abbreviate(String.t() | nil) :: String.t() | nil
  def abbreviate(nil), do: nil

  def abbreviate(name) do
    name = name |> String.normalize(:nfc) |> String.replace(~r/\s+/u, " ") |> String.trim()
    {rest, note} = split_note(name)
    {base, forms} = take_forms(rest, [])

    # The note is written small only after a form it belongs to; `BIURO POMOCY W ORGANIZACJI` is a name.
    note = if forms == [], do: nil, else: note && String.downcase(note)
    if forms == [], do: name, else: Enum.join([base | forms] ++ List.wrap(note), " ")
  end

  defp split_note(name) do
    case Regex.run(note_tail(), name, return: :index) do
      [{start, _length}] ->
        {binary_part(name, 0, start), name |> binary_part(start, byte_size(name) - start) |> String.trim()}

      nil ->
        {name, nil}
    end
  end

  defp take_forms(rest, forms) do
    Enum.find_value(tails(), {rest, forms}, fn {abbreviation, tail} ->
      case Regex.run(tail, rest, return: :index) do
        [{start, _length}] -> take_forms(binary_part(rest, 0, start), [abbreviation | forms])
        nil -> nil
      end
    end)
  end

  @doc """
  Splits a name into the plain name and the legal forms it ends in (with a note on the company's state after them),
  as they stand, but for the note, which is in lower case; `legal_form` is `nil` when it ends in none.
  """
  @spec split(String.t() | nil) :: %{base_name: String.t() | nil, legal_form: String.t() | nil}
  def split(nil), do: %{base_name: nil, legal_form: nil}

  def split(name) do
    name = name |> String.replace(~r/\s+/u, " ") |> String.trim()

    case Regex.run(known_tail(), name) do
      [suffix, legal_form] ->
        %{
          base_name: binary_part(name, 0, byte_size(name) - byte_size(suffix)),
          legal_form: Regex.replace(note_tail(), legal_form, &String.downcase/1)
        }

      nil ->
        %{base_name: name, legal_form: nil}
    end
  end

  @doc """
  The kind of company the income tax tells apart, for a legal form: a limited company or a civil partnership, and `nil`
  for any other form (or several), which the name alone keeps.
  """
  @spec kind(String.t() | nil) :: :limited_company | :civil_partnership | nil
  def kind(nil), do: nil

  def kind(legal_form) do
    case abbreviate("name " <> Regex.replace(note_tail(), legal_form, "")) do
      "name sp. z o.o." -> :limited_company
      "name s.c." -> :civil_partnership
      _other -> nil
    end
  end
end
