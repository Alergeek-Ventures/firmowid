defmodule Firmowid.TimeFormatter do
  @moduledoc """
  Formats durations, dates and relative times for e-mails and the interface.
  """

  use Gettext, backend: Firmowid.Gettext

  def format_timer(duration, :with_seconds) when is_integer(duration) do
    hours = div(duration, 60 * 60)
    minutes = rem(div(duration, 60), 60)
    seconds = rem(duration, 60)

    "#{pad_time(hours)}:#{pad_time(minutes)}:#{pad_time(seconds)}"
  end

  def format_timer(duration) when is_integer(duration) do
    hours = div(duration, 3600)
    minutes = rem(div(duration, 60), 60)

    "#{pad_time(hours)}:#{pad_time(minutes)}"
  end

  defp pad_time(time), do: time |> Integer.to_string() |> String.pad_leading(2, "0")

  @doc """
  Format seconds into a human-readable string with hours and minutes.
  Example: "241 h 12 min"
  """
  def format_duration(seconds) when seconds < 60 do
    pgettext("duration", "%{seconds} s", seconds: seconds)
  end

  def format_duration(seconds) do
    hours = div(seconds, 3600)
    minutes = div(rem(seconds, 3600), 60)

    [
      if(hours > 0, do: pgettext("duration", "%{hours} h", hours: hours)),
      if(minutes > 0, do: pgettext("duration", "%{minutes} min", minutes: minutes))
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" ")
  end

  def format_date(date) when is_binary(date) do
    date
    |> Date.from_iso8601!()
    |> format_date()
  end

  def format_date(date) do
    Calendar.strftime(date, "%d.%m.%Y")
  end

  @doc """
  Formats a date range compactly, omitting repeated month and year parts.
  """
  @spec format_date_range(Date.t(), Date.t()) :: String.t()
  def format_date_range(%Date{} = start_date, %Date{} = end_date) do
    cond do
      start_date.year == end_date.year and start_date.month == end_date.month ->
        "#{Calendar.strftime(start_date, "%d")}-#{format_date(end_date)}"

      start_date.year == end_date.year ->
        "#{Calendar.strftime(start_date, "%d.%m")}-#{format_date(end_date)}"

      true ->
        "#{format_date(start_date)}-#{format_date(end_date)}"
    end
  end

  @doc """
  Formats a moment as the date and time in Poland, e.g. "05.03.2026, 14:20".
  """
  @spec format_local_datetime(DateTime.t()) :: String.t()
  def format_local_datetime(%DateTime{} = datetime) do
    datetime |> DateTime.shift_zone!("Europe/Warsaw") |> Calendar.strftime("%d.%m.%Y, %H:%M")
  end

  def format_date(date, format) do
    Cldr.Date.to_string!(date, Firmowid.Cldr, format: format)
  end

  @doc """
  Format DateTime as localized relative time, e.g. "2 dni temu".
  """
  def format_relative_time(datetime, now \\ DateTime.utc_now())

  def format_relative_time(%DateTime{} = datetime, now) do
    seconds =
      now
      |> DateTime.diff(datetime, :second)
      |> max(0)

    cond do
      seconds < 60 -> gettext("just now")
      seconds < 3600 -> pgettext("relative time", "%{minutes} min ago", minutes: div(seconds, 60))
      seconds < 86_400 -> pgettext("relative time", "%{hours} hr ago", hours: div(seconds, 3600))
      true -> ngettext("%{count} day ago", "%{count} days ago", div(seconds, 86_400))
    end
  end

  def format_relative_time(%NaiveDateTime{} = datetime, now) do
    datetime
    |> DateTime.from_naive!("Etc/UTC")
    |> format_relative_time(now)
  end
end
