defmodule Firmowid.Invoicing.RecurringInvoice.Schedule do
  @moduledoc """
  The days a cycle's invoices fall on. An occurrence is known by its period, the first day of its
  month, so it stays the same one when the day of issue changes.
  """

  @steps %{monthly: 1, quarterly: 3, yearly: 12}

  @typedoc "What the schedule needs of a cycle, saved or still being set up."
  @type cycle :: %{
          :rhythm => :monthly | :quarterly | :yearly,
          :issue_day => 1..31,
          :issue_date => Date.t(),
          :ends_on => Date.t() | nil,
          optional(any()) => any()
        }

  @doc "Every period of the cycle whose invoice falls on `until` or earlier."
  @spec periods(cycle(), Date.t()) :: [Date.t()]
  def periods(cycle, until), do: cycle |> stream() |> Enum.take_while(&(not Date.after?(date(cycle, &1), until)))

  @doc "The first `count` periods of the cycle, however far they reach."
  @spec first_periods(cycle(), pos_integer()) :: [Date.t()]
  def first_periods(cycle, count), do: cycle |> stream() |> Enum.take(count)

  @doc "The day the invoice of a period is planned for."
  @spec date(cycle(), Date.t()) :: Date.t()
  def date(cycle, period) do
    if period == Date.beginning_of_month(cycle.issue_date),
      do: cycle.issue_date,
      else: %{period | day: min(cycle.issue_day, Date.days_in_month(period))}
  end

  defp stream(cycle) do
    first = Date.beginning_of_month(cycle.issue_date)

    0
    |> Stream.iterate(&(&1 + @steps[cycle.rhythm]))
    |> Stream.map(&Date.shift(first, month: &1))
    |> Stream.take_while(&(is_nil(cycle.ends_on) or not Date.after?(date(cycle, &1), cycle.ends_on)))
  end
end
