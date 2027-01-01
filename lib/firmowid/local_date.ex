defmodule Firmowid.LocalDate do
  @moduledoc """
  Today's date in Poland (Europe/Warsaw), for documents and business days.

  The server clock runs in UTC, where the day changes one or two hours after Polish midnight.
  """

  @timezone "Europe/Warsaw"

  @doc """
  Returns the current moment; the `:now` application env, a `DateTime`, overrides the clock, as
  tests do to stand right after Polish midnight.
  """
  @spec now() :: DateTime.t()
  def now, do: Application.get_env(:firmowid, :now) || DateTime.utc_now()

  @doc "Returns today's date in Poland."
  @spec today() :: Date.t()
  def today, do: of(now())

  @doc "Returns the date in Poland at a moment in time; one stored without its zone is in UTC."
  @spec of(DateTime.t() | NaiveDateTime.t()) :: Date.t()
  def of(%DateTime{} = moment), do: moment |> DateTime.shift_zone!(@timezone) |> DateTime.to_date()

  def of(%NaiveDateTime{} = moment), do: moment |> DateTime.from_naive!("Etc/UTC") |> of()

  @doc "Returns the moment the date begins in Poland: midnight."
  @spec start_of(Date.t()) :: DateTime.t()
  def start_of(%Date{} = date), do: DateTime.new!(date, ~T[00:00:00], @timezone)

  @doc "Returns the moment the date ends in Poland: midnight of the next day."
  @spec end_of(Date.t()) :: DateTime.t()
  def end_of(%Date{} = date), do: date |> Date.add(1) |> start_of()

  @doc "Returns the last working day before the date, skipping weekends and public holidays in Poland."
  @spec working_day_before(Date.t()) :: Date.t()
  def working_day_before(date) do
    day = Date.add(date, -1)
    if working_day(day) == day, do: day, else: working_day_before(day)
  end

  @doc """
  Returns the date, or the first working day after it when it falls on a weekend or a public
  holiday in Poland (art. 12 § 5 of the Tax Ordinance, art. 115 of the Civil Code).
  """
  @spec working_day(Date.t()) :: Date.t()
  def working_day(date) do
    if Date.day_of_week(date) in [6, 7] or date in holidays(date.year),
      do: working_day(Date.add(date, 1)),
      else: date
  end

  @doc "Returns the working day that is `count` working days after the date, which itself does not count."
  @spec add_working_days(Date.t(), pos_integer()) :: Date.t()
  def add_working_days(date, count),
    do: Enum.reduce(1..count, date, fn _day, last -> last |> Date.add(1) |> working_day() end)

  # The days off of the act of 18 January 1951 that may fall on a weekday; the Christmas Eve
  # since 2025. Easter Monday and Corpus Christi follow Easter Sunday by 1 and 60 days.
  defp holidays(year) do
    easter = easter_sunday(year)

    fixed =
      for {month, day} <- [
            {1, 1},
            {1, 6},
            {5, 1},
            {5, 3},
            {8, 15},
            {11, 1},
            {11, 11},
            {12, 25},
            {12, 26}
          ],
          do: Date.new!(year, month, day)

    christmas_eve = if year >= 2025, do: [Date.new!(year, 12, 24)], else: []

    [Date.add(easter, 1), Date.add(easter, 60)] ++ fixed ++ christmas_eve
  end

  # The anonymous Gregorian algorithm (Meeus, Jones, Butcher).
  defp easter_sunday(year) do
    a = rem(year, 19)
    b = div(year, 100)
    c = rem(year, 100)
    h = rem(19 * a + b - div(b, 4) - div(b - div(b + 8, 25) + 1, 3) + 15, 30)
    l = rem(32 + 2 * rem(b, 4) + 2 * div(c, 4) - h - rem(c, 4), 7)
    m = div(a + 11 * h + 22 * l, 451)
    month = div(h + l - 7 * m + 114, 31)

    Date.new!(year, month, rem(h + l - 7 * m + 114, 31) + 1)
  end
end
