defmodule Firmowid.Finances.Transaction.Calculations.SalaryLinkedAutomatically do
  @moduledoc """
  Whether Firmowid linked the transfer to its salary by itself: false when a person did, nil when
  the transfer pays no salary or the event log does not tell, as for the oldest links and for
  whoever may not read it.
  """
  use Ash.Resource.Calculation

  alias Firmowid.Events

  @impl true
  def load(_query, _opts, _context), do: [:salary_month]

  @impl true
  def calculate(transactions, _opts, context) do
    paying = for %{salary_month: %Date{}} = transaction <- transactions, do: transaction.id
    events = events(paying, transactions, context)

    # Newest first, and the salary still stands, so the first one is the link.
    Enum.map(transactions, fn transaction ->
      case events[transaction.id] do
        [event | _earlier] -> event.metadata["source"] == "auto_match"
        nil -> nil
      end
    end)
  end

  defp events([], _transactions, _context), do: %{}

  defp events(ids, [%resource{} | _rest], context) do
    %{record_ids: ids, resource: resource, actions: [:connect_salary]}
    |> Events.list_events!(Ash.Context.to_opts(context))
    |> Enum.group_by(& &1.record_id)
  end
end
