defmodule FirmowidWeb.Timetracker.Utilities.LeavePresentation do
  @moduledoc """
  Shared labels and formatting for leave request UI.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.LocalDate

  @type reason ::
          :sick | :vacation | :unpaid | :indisposition | :rest | :other
  @type status :: :pending | :accepted | :declined
  @type label_style :: :short | :full

  @spec reason_label(reason(), label_style()) :: String.t()
  def reason_label(reason, style \\ :full)

  def reason_label(:vacation, :short), do: pgettext("leave type, short", "Annual")
  def reason_label(:sick, :short), do: pgettext("leave type, short", "Sick")
  def reason_label(:unpaid, :short), do: pgettext("leave type, short", "Unpaid")
  def reason_label(:vacation, :full), do: pgettext("leave type", "Annual leave")
  def reason_label(:sick, :full), do: pgettext("leave type", "Sick leave")
  def reason_label(:unpaid, :full), do: pgettext("leave type", "Unpaid leave")
  def reason_label(:indisposition, _), do: pgettext("leave type", "Indisposition")
  def reason_label(:rest, _), do: pgettext("leave type", "Rest")
  def reason_label(:other, _), do: pgettext("leave type", "Other")

  @spec status_label(status()) :: String.t()
  def status_label(:pending), do: gettext("Pending")
  def status_label(:accepted), do: pgettext("leave request status", "approved")
  def status_label(:declined), do: pgettext("leave request status", "rejected")

  @spec status_badge_styles(status()) :: String.t()
  def status_badge_styles(:pending), do: "bg-teal-100! text-teal-700!"
  def status_badge_styles(:accepted), do: "bg-moss-100! text-moss-700!"
  def status_badge_styles(:declined), do: "bg-brick-100! text-brick-700!"

  @spec format_range(Date.t(), Date.t()) :: String.t()
  def format_range(%Date{} = from, %Date{} = to) when from == to do
    "#{pad(to.day)}.#{pad(to.month)}.#{to.year}"
  end

  def format_range(%Date{} = from, %Date{} = to) when from.year == to.year and from.month == to.month do
    "#{from.day}-#{pad(to.day)}.#{pad(to.month)}.#{to.year}"
  end

  def format_range(%Date{} = from, %Date{} = to) when from.year == to.year do
    "#{pad(from.day)}.#{pad(from.month)}-#{pad(to.day)}.#{pad(to.month)}.#{to.year}"
  end

  def format_range(%Date{} = from, %Date{} = to) do
    "#{pad(from.day)}.#{pad(from.month)}.#{from.year}-#{pad(to.day)}.#{pad(to.month)}.#{to.year}"
  end

  @doc """
  How many days from Monday to Friday an absence takes, and how many of them are public holidays in
  Poland. `nil` without two dates in order, at most a year apart, so a year still being typed
  gives nothing.

  The yearly sum of absences counts the same days, holidays included, in SQL
  (`:clamped_days_in_year` in `Firmowid.Timetracker.LeaveRequest`): change both together.
  """
  @spec count_days(term(), term()) :: {non_neg_integer(), non_neg_integer()} | nil
  def count_days(%Date{} = from, %Date{} = to) do
    if Date.diff(to, from) in 0..365 do
      weekdays = from |> Date.range(to) |> Enum.filter(&(Date.day_of_week(&1) < 6))
      {length(weekdays), Enum.count(weekdays, &(LocalDate.working_day(&1) != &1))}
    end
  end

  def count_days(_from, _to), do: nil

  @spec filter_by_search([map()], String.t() | nil, label_style()) :: [map()]
  def filter_by_search(requests, search, label_style \\ :full)
  def filter_by_search(requests, search, _label_style) when search in [nil, ""], do: requests

  def filter_by_search(requests, search, label_style) do
    q = String.downcase(search)

    Enum.filter(requests, fn request ->
      [
        reason_label(request.reason, label_style),
        status_label(request.status),
        to_string(request.note || ""),
        format_range(request.starts_on, request.ends_on)
      ]
      |> Enum.join(" ")
      |> String.downcase()
      |> String.contains?(q)
    end)
  end

  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")
end
