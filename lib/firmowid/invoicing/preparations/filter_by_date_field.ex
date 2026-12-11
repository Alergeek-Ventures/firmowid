defmodule Firmowid.Invoicing.Preparations.FilterByDateField do
  @moduledoc """
  Preparation that filters by a configurable date field.

  Supports `date_field` argument values:
  - `:issue_date` — filter on `issue_date`
  - `:sale_date` — filter on `sale_date`
  - `:due_date` — filter on `due_date`
  - `:any` — OR filter on `issue_date` and `sale_date`

  With `effective?: true` the sale and due dates are the invoice's after its corrections
  (`effective_sale_date`, `effective_due_date`); the issue date is always the invoice's own.

  Requires `date_from` and `date_to` arguments on the action.
  Skips filtering if neither date argument is provided.
  """
  use Ash.Resource.Preparation

  import Ash.Expr, only: [expr: 1, ref: 1]

  require Ash.Query

  @impl true
  def prepare(query, opts, _context) do
    date_from = query.arguments[:date_from]
    date_to = query.arguments[:date_to]
    date_field = query.arguments[:date_field] || :issue_date
    field = &column(&1, Keyword.get(opts, :effective?, false))

    if is_nil(date_from) and is_nil(date_to) do
      query
    else
      apply_date_filter(query, date_field, field, date_from, date_to)
    end
  end

  defp apply_date_filter(query, :any, field, date_from, date_to) do
    issued = within(field.(:issue_date), date_from, date_to)
    sold = within(field.(:sale_date), date_from, date_to)
    Ash.Query.filter(query, ^issued or ^sold)
  end

  defp apply_date_filter(query, date_field, field, date_from, date_to)
       when date_field in [:issue_date, :sale_date, :due_date] do
    Ash.Query.filter(query, ^within(field.(date_field), date_from, date_to))
  end

  defp column(:sale_date, true = _effective?), do: :effective_sale_date
  defp column(:due_date, true = _effective?), do: :effective_due_date
  defp column(date_field, _effective?), do: date_field

  defp within(field, date_from, nil), do: expr(^ref(field) >= ^date_from)
  defp within(field, nil, date_to), do: expr(^ref(field) <= ^date_to)

  defp within(field, date_from, date_to), do: expr(^ref(field) >= ^date_from and ^ref(field) <= ^date_to)
end
