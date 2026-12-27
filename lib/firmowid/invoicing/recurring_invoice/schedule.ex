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
  def periods(cycle, until) do
    last = if cycle.ends_on, do: Enum.min([cycle.ends_on, until], Date), else: until
    first = Date.beginning_of_month(cycle.issue_date)

    0
    |> Stream.iterate(&(&1 + @steps[cycle.rhythm]))
    |> Stream.map(&Date.shift(first, month: &1))
    |> Enum.take_while(&(not Date.after?(date(cycle, &1), last)))
  end

  @doc "The day the invoice of a period is planned for."
  @spec date(cycle(), Date.t()) :: Date.t()
  def date(cycle, period) do
    if period == Date.beginning_of_month(cycle.issue_date),
      do: cycle.issue_date,
      else: %{period | day: min(cycle.issue_day, Date.days_in_month(period))}
  end
end
