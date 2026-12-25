defmodule FirmowidWeb.Invoicing.SalesInvoices.Utilities.PaymentDateSuggestions do
  @moduledoc """
  Builds and applies quick date suggestions for sales invoice payment forms.
  """

  use Gettext, backend: Firmowid.Gettext

  @type suggestion_target :: :sale_date | :due_date
  @type suggestion_key ::
          :today
          | :end_of_previous_month
          | {:days, 1..365}
          | :end_of_current_month

  @due_date_terms ~w(days_3 days_7 days_14 days_21 days_30 end_of_current_month)

  @doc """
  Returns available sale date suggestions.
  """
  @spec sale_date_suggestions() :: [{String.t(), String.t()}]
  def sale_date_suggestions do
    [
      {"today", gettext("today")},
      {"end_of_previous_month", gettext("last day of previous month")}
    ]
  end

  @doc """
  Parses a payment date field name used by the UI.
  """
  @spec parse_target(String.t()) :: suggestion_target() | nil
  def parse_target("sale_date"), do: :sale_date
  def parse_target("due_date"), do: :due_date
  def parse_target(_), do: nil

  @doc """
  Returns available due date suggestions. The term the client had last time (see
  `payment_term/2`), when given, comes first and says so.
  """
  @spec due_date_suggestions(String.t() | nil) :: [{String.t(), String.t()}]
  def due_date_suggestions(last_term \\ nil) do
    terms = for term <- @due_date_terms, term != last_term, do: {term, term_label(term)}

    if last_term,
      do: [{last_term, gettext("last time: %{term}", term: term_label(last_term))} | terms],
      else: terms
  end

  @doc """
  The suggestion key of an issued invoice's payment term, or `nil` for a term no suggestion gives.

  A due date at the end of the issue month is a rule of its own, as its number of days
  changes every month.
  """
  @spec payment_term(Date.t(), Date.t()) :: String.t() | nil
  def payment_term(issue_date, due_date) do
    days = Date.diff(due_date, issue_date)

    cond do
      due_date == Date.end_of_month(issue_date) -> "end_of_current_month"
      days in 1..365 -> "days_#{days}"
      true -> nil
    end
  end

  defp term_label("end_of_current_month"), do: gettext("end of current month")

  defp term_label("days_" <> days), do: ngettext("%{count} day", "%{count} days", String.to_integer(days))

  @doc """
  Parses a suggestion key used by the UI.
  """
  @spec parse_suggestion(String.t()) :: suggestion_key() | nil
  def parse_suggestion("today"), do: :today
  def parse_suggestion("end_of_previous_month"), do: :end_of_previous_month
  def parse_suggestion("end_of_current_month"), do: :end_of_current_month

  def parse_suggestion("days_" <> days) do
    case Integer.parse(days) do
      {days, ""} when days in 1..365 -> {:days, days}
      _other -> nil
    end
  end

  def parse_suggestion(_), do: nil

  @doc """
  Applies a date suggestion to payment form params.

  Due-date day offsets are counted from the invoice issue date.
  The end-of-current-month suggestion uses the real current month.
  """
  @spec apply_suggestion(map(), suggestion_target(), suggestion_key(), Date.t(), Date.t()) ::
          map()
  def apply_suggestion(params, target, suggestion, issue_date, today \\ Date.utc_today()) do
    date = suggested_date(target, suggestion, issue_date, today)

    Map.put(params, Atom.to_string(target), Date.to_iso8601(date))
  end

  defp suggested_date(:sale_date, :today, _issue_date, today), do: today

  defp suggested_date(:sale_date, :end_of_previous_month, _issue_date, today) do
    today
    |> Date.beginning_of_month()
    |> Date.add(-1)
  end

  defp suggested_date(:due_date, {:days, days}, issue_date, _today), do: Date.add(issue_date, days)

  defp suggested_date(:due_date, :end_of_current_month, _issue_date, today), do: Date.end_of_month(today)
end
