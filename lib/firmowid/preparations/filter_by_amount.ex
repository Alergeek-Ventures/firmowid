defmodule Firmowid.Preparations.FilterByAmount do
  @moduledoc """
  Preparation that filters invoice and transaction listings by amount regardless of sign.

  Cost invoices and expenses are stored as negative amounts and corrections may change
  the sign, so `amount_from` and `amount_to` compare the absolute value, both inclusive.
  The `field` option names the Money compared, `:amount` by default; an invoice listing
  that shows each invoice after its corrections compares `:effective_amount`.
  """
  use Ash.Resource.Preparation

  import Ash.Expr, only: [expr: 1, ref: 1]

  require Ash.Query

  @impl true
  def prepare(query, opts, _context) do
    field = Keyword.get(opts, :field, :amount)
    amount = expr(get_path(^ref(field), [:amount]))

    # Ash has no abs/1; the explicit type keeps Ash from comparing the result as Money.
    absolute = expr(type(fragment("abs(?)", ^amount), :decimal))

    query
    |> filter_if(query.arguments[:amount_from], &expr(^absolute >= ^&1))
    |> filter_if(query.arguments[:amount_to], &expr(^absolute <= ^&1))
  end

  defp filter_if(query, nil, _filter), do: query
  defp filter_if(query, bound, filter), do: Ash.Query.filter(query, ^filter.(bound))
end
