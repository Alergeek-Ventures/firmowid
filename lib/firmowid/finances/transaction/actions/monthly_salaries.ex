defmodule Firmowid.Finances.Transaction.Actions.MonthlySalaries do
  @moduledoc "Lists every employee salary of one month with its hours record state and paying transfer, without ranking filters."

  use Ash.Resource.Actions.Implementation

  alias Firmowid.Core.Member
  alias Firmowid.Finances
  alias Firmowid.Payroll
  alias Firmowid.Scope
  alias Firmowid.Timetracker

  @impl true
  def run(input, _opts, context) do
    scope = Scope.new!(context.actor, context.tenant)
    month = Date.beginning_of_month(input.arguments.month)
    query = input.arguments[:query] && normalize(input.arguments.query)

    case member_filter(input.arguments, scope) do
      :none ->
        {:ok, []}

      filter ->
        {:ok, salaries(filter, month, query, scope)}
    end
  end

  defp salaries(filter, month, query, scope) do
    hours_statuses =
      %{month: month.month, year: month.year, submission_status: nil}
      |> Timetracker.list_hours_records!(load: [:member], scope: scope)
      |> Enum.group_by(& &1.member_id, & &1.submission_status)

    transactions =
      %{salary_month: month}
      |> Finances.list_transactions!(load: [:salary_linked_automatically?], scope: scope)
      |> Map.new(&{&1.salary_member_id, &1})

    %{active_at: Date.end_of_month(month)}
    |> Map.merge(filter)
    |> Payroll.list_salaries!(
      load: [member: :user, monthly_amount: [month: month], payout_estimates: [month: month]],
      scope: scope
    )
    # An archived membership still counts for the months it worked.
    |> Enum.reject(&(not Payroll.paid_in_month?(&1.member, month)))
    |> Enum.map(fn %{member: member} = salary ->
      transaction = transactions[member.id]

      %{
        member_id: member.id,
        user_id: member.user_id,
        name: member.name || (member.user && to_string(member.user.email)) || "",
        month: month,
        hourly_rate: salary.hourly_rate,
        expected_amount: salary.monthly_amount,
        payout_estimates: salary.payout_estimates,
        hours_submission_status: hours_status(Map.get(hours_statuses, member.id, [])),
        connected_transaction_id: transaction && transaction.id,
        linked_automatically?: transaction && transaction.salary_linked_automatically?
      }
    end)
    |> Enum.filter(&(is_nil(query) or String.contains?(normalize(&1.name), query)))
    |> Enum.sort_by(& &1.name)
  end

  defp member_filter(arguments, scope) do
    case {Map.get(arguments, :member_id), Map.get(arguments, :user_id)} do
      {member_id, _user_id} when is_binary(member_id) ->
        %{member_id: member_id}

      {nil, nil} ->
        %{}

      {nil, user_id} ->
        case Member.list!(query: [filter: [user_id: user_id]], scope: scope) do
          [member | _] -> %{member_id: member.id}
          [] -> :none
        end
    end
  end

  defp hours_status(statuses) do
    cond do
      :submitted in statuses -> :submitted
      :withdrawn in statuses -> :withdrawn
      true -> :missing
    end
  end

  defp normalize(text), do: text |> AnyAscii.transliterate() |> IO.iodata_to_binary() |> String.downcase()
end
