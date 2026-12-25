defmodule FirmowidWeb.Development.Utilities.PhoneBriefing do
  @moduledoc """
  The inbox as a short spoken call, for the scenario preview: a greeting, the first three matters,
  how many are left and, when one of the three is a leave request, a question the person answers.

  The text is Polish only and written for a voice: names have no legal forms, amounts no thousands
  separators and dates are said in words. Matters without a sentence of their own are read by
  their title, as it stands.
  """

  alias FirmowidWeb.Inbox.Utilities.Queue
  alias FirmowidWeb.Inbox.Utilities.Queue.Item
  alias FirmowidWeb.Infrastructure.Utilities.PolishQuantity

  @spoken 3

  @doc "What the caller says, one sentence or two per line."
  @spec lines([Item.t()], Date.t()) :: [String.t()]
  def lines(items, today) do
    {first, rest} = items |> matters() |> Enum.split(@spoken)
    count = length(first) + length(rest)

    [
      "Dzień dobry, tu Twoja firma. Mam dla Ciebie #{PolishQuantity.quantity(count, "sprawę", "sprawy", "spraw")}."
    ] ++
      Enum.map(first, &sentence(&1, today)) ++
      if(rest == [],
        do: [],
        else: [
          "Poza tym w Skrzynce jeszcze #{PolishQuantity.quantity(length(rest), "sprawa", "sprawy", "spraw")}."
        ]
      ) ++ if(leave_request(items), do: ["Zatwierdzić urlop?"], else: [])
  end

  @doc "The leave request the call asks about, if it is among the matters read out."
  @spec leave_request([Item.t()]) :: Item.t() | nil
  def leave_request(items), do: items |> matters() |> Enum.take(@spoken) |> Enum.find(&match?("leave-" <> _, &1.id))

  @doc "The decision on a leave request, repeated with the person and the dates."
  @spec reply(Item.t(), String.t()) :: String.t()
  def reply(item, "accept"), do: "Urlop zatwierdzony: #{item.person}, #{dates(item.date_range)}."

  def reply(item, "tomorrow"), do: "Wracamy do tego jutro: #{item.person}, urlop #{dates(item.date_range)}."

  defp matters(items), do: for({section, items} <- Queue.by_section(items), section != :info, item <- items, do: item)

  defp sentence(%{id: "leave-" <> _} = item, _today), do: "#{item.person} prosi o urlop #{dates(item.date_range)}."

  defp sentence(%{id: "overdue-sales-" <> _} = item, today),
    do: "Klient #{name(item.person)} nie zapłacił faktury na #{amount(item.amount)}. #{deadline(item.due_on, today)}"

  defp sentence(%{id: "due-cost-" <> _} = item, today),
    do: "Do zapłaty faktura od #{name(item.person)}, #{amount(item.amount)}. #{deadline(item.due_on, today)}"

  defp sentence(item, _today), do: "#{item.title}."

  defp deadline(due_on, today) do
    case Date.diff(due_on, today) do
      0 ->
        "Termin mija dziś."

      days when days < 0 ->
        "Termin minął #{PolishQuantity.quantity(-days, "dzień", "dni", "dni")} temu."

      days ->
        "Termin mija za #{PolishQuantity.quantity(days, "dzień", "dni", "dni")}."
    end
  end

  defp name(party), do: String.replace(party, ~r/,? (sp\. z o\.o\.|S\.A\.)$/i, "")

  # "4 920,00 zł" -> "4920 złotych"; anything else is read as it stands.
  defp amount(text) do
    case Regex.run(~r/^([\d\s]+),(\d\d)\s*zł$/u, text) do
      [_text, whole, "00"] ->
        zlotys(whole)

      [_text, whole, rest] ->
        "#{zlotys(whole)} #{PolishQuantity.quantity(String.to_integer(rest), "grosz", "grosze", "groszy")}"

      nil ->
        text
    end
  end

  defp zlotys(whole) do
    whole
    |> String.replace(~r/\s/u, "")
    |> String.to_integer()
    |> PolishQuantity.quantity("złoty", "złote", "złotych")
  end

  # "08.01–12.01" -> "od ósmego do dwunastego stycznia". A leap year accepts every day an item can have.
  defp dates(range) do
    [from, to] =
      for date <- String.split(range, "–") do
        [day, month] = date |> String.split(".") |> Enum.map(&String.to_integer/1)
        Date.new!(2024, month, day)
      end

    if from.month == to.month,
      do: "od #{day(from)} do #{day(to)} #{month(to)}",
      else: "od #{day(from)} #{month(from)} do #{day(to)} #{month(to)}"
  end

  defp day(date), do: Firmowid.Cldr.Number.to_string!(date.day, format: :spellout_ordinal_masculine_genitive, locale: :pl)

  defp month(date), do: Firmowid.Cldr.Date.to_string!(date, format: "MMMM", locale: :pl)
end
