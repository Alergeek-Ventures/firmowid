defmodule Firmowid.Finances.SalaryTitle do
  @moduledoc """
  Reads from a transfer title which salary month it pays.

  Automatic matching only uses it to hold back, so whatever the title says beyond a month, the name
  and a few plain words is doubt: that costs one click and never links a wrong salary.
  """

  alias Firmowid.Finances.PersonName

  @months %{
    ~w(styczen stycznia styczniu january) => 1,
    ~w(luty lutego lutym february) => 2,
    ~w(marzec marca marcu march) => 3,
    ~w(kwiecien kwietnia kwietniu april) => 4,
    ~w(maj maja maju may) => 5,
    ~w(czerwiec czerwca czerwcu june) => 6,
    ~w(lipiec lipca lipcu july) => 7,
    ~w(sierpien sierpnia sierpniu august) => 8,
    ~w(wrzesien wrzesnia wrzesniu september) => 9,
    ~w(pazdziernik pazdziernika pazdzierniku october) => 10,
    ~w(listopad listopada listopadzie november) => 11,
    ~w(grudzien grudnia grudniu december) => 12
  }
  @month_numbers for {names, number} <- @months, name <- names, into: %{}, do: {name, number}

  # The words of a plain salary title. A trip, a bonus, a part, a contract or an overdue month has
  # others, and no list of those would be complete.
  @plain_words ~w(wynagrodzenie wynagrodzenia pensja pensji wyplata wyplaty przelew za z tytulu tyt
                  miesiac mies mc m c rok roku r i netto salary pay payroll payment for the month of)

  # Not inside a longer number or a full date, such as 10.11.2026.
  @month_year ~r/(?<!\d)(?<!\d[\/.-])(0?[1-9]|1[0-2])[\/.-](20\d\d|\d\d)(?![\/.-]?\d)/
  @year_month ~r/(?<!\d)(?<!\d[\/.-])(20\d\d)[\/.-](0[1-9]|1[0-2])(?![\/.-]?\d)/
  @year ~r/(?<!\d)20\d\d(?!\d)/

  @doc """
  The first day of the one month the title names, `:none` when it names none, or `:doubtful` when
  it names several or says anything else than a plain salary.

  `names` are the ways the employee's name is written. A title may hold the whole name, whose words
  are not months then, as in Maja Kowalska; a name of one word could be the month itself. A month
  written without a year is the last such month up to the transfer.
  """
  @spec month(String.t() | nil, Date.t(), [String.t() | nil]) :: Date.t() | :none | :doubtful
  def month(title, booking_date, names) do
    title = normalize(title)
    name_words = names |> Enum.flat_map(&PersonName.parts/1) |> Enum.uniq()
    words = title |> words() |> without_name(names)

    numeric =
      for([_all, month, year] <- Regex.scan(@month_year, title), do: first_day(year, month)) ++
        for [_all, year, month] <- Regex.scan(@year_month, title), do: first_day(year, month)

    rest = title |> String.replace(@month_year, " ") |> String.replace(@year_month, " ")
    {named, others} = Enum.split_with(words, &is_map_key(@month_numbers, &1))

    {years, rest} =
      if named == [], do: {[], rest}, else: {years(rest), String.replace(rest, @year, " ")}

    months =
      for word <- named,
          month = @month_numbers[word],
          year <- if(years == [], do: [last_year_of(month, booking_date)], else: years),
          do: Date.new!(year, month, 1)

    # A number left after the month may be another month, an ordinal or a document.
    if String.match?(rest, ~r/\d/) or Enum.any?(others, &(&1 not in @plain_words)) or
         Enum.any?(named, &(&1 in name_words)),
       do: :doubtful,
       else: single(Enum.uniq(numeric ++ months))
  end

  defp without_name(words, names) do
    Enum.find_value(names, words, fn name ->
      parts = PersonName.parts(name)
      if length(parts) > 1 and parts -- words == [], do: words -- parts
    end)
  end

  defp single([]), do: :none
  defp single([month]), do: month
  defp single(_several), do: :doubtful

  defp years(title), do: for([year] <- Regex.scan(@year, title), uniq: true, do: String.to_integer(year))

  defp first_day(year, month) do
    year = String.to_integer(year)
    Date.new!(if(year < 100, do: 2000 + year, else: year), String.to_integer(month), 1)
  end

  defp last_year_of(month, booking_date) do
    if month > booking_date.month, do: booking_date.year - 1, else: booking_date.year
  end

  defp words(title), do: String.split(title, ~r/[^a-z]+/, trim: true)

  defp normalize(nil), do: ""

  defp normalize(title), do: title |> AnyAscii.transliterate() |> IO.iodata_to_binary() |> String.downcase()
end
