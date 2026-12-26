defmodule Firmowid.Analysis.Actions.ListMonths do
  @moduledoc "Returns the monthly figures of the analysis screen's trends, for the authenticated member's organization."
  use Ash.Resource.Actions.Implementation

  alias Ash.Error.Changes.InvalidArgument
  alias Firmowid.Analysis
  alias Firmowid.Scope

  # As long as the longest period of the analysis screen.
  @max_months 36

  @impl true
  def run(%{arguments: %{from: from, to: to}}, _opts, %{actor: actor, tenant: tenant}) do
    from = Date.beginning_of_month(from)
    to = Date.beginning_of_month(to)

    cond do
      Date.before?(to, from) ->
        {:error, InvalidArgument.exception(field: :to, message: "must not be before from")}

      Date.after?(to, Date.shift(from, month: @max_months - 1)) ->
        {:error,
         InvalidArgument.exception(
           field: :to,
           message: "must be within #{@max_months} months of from"
         )}

      true ->
        # The summary is read with the actor's own access and checks the organization.
        summary = Analysis.period_summary({from, to}, [], %Scope{actor: actor, tenant: tenant})
        {:ok, Enum.map(summary.months, &month/1)}
    end
  end

  defp month(month) do
    %{
      month: month.month,
      closed: month.closed?,
      income: month.totals.total_income,
      costs: Decimal.sub(0, month.totals.total_expenses),
      result: month.totals.net_profit,
      unpaid_income: month.unpaid.income,
      unpaid_costs: month.unpaid.expenses
    }
  end
end
