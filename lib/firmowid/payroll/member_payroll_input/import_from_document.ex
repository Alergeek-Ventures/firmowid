defmodule Firmowid.Payroll.MemberPayrollInput.ImportFromDocument do
  @moduledoc "Imports known monthly payroll facts while retaining previously sourced values."

  use Ash.Resource.Actions.Implementation

  alias Firmowid.Payroll.MemberPayrollInput
  alias Firmowid.Scope

  @impl true
  def run(input, _opts, context) do
    with %{member_id: raw_member_id, salary_month: %Date{day: 1} = salary_month} <-
           input.arguments.attributes,
         {:ok, member_id} when is_binary(member_id) <- Ash.Type.cast_input(:uuid, raw_member_id) do
      import(member_id, salary_month, input.arguments.attributes, context)
    else
      _ -> {:error, field: :attributes, message: "is invalid"}
    end
  end

  defp import(member_id, salary_month, attributes, context) do
    scope = Scope.new!(context.actor, context.tenant)

    incoming =
      attributes
      |> Map.take(Ash.Resource.Info.action(MemberPayrollInput, :update).accept)
      |> Enum.reject(fn {_key, value} -> is_nil(value) end)
      |> Map.new()

    identity = %{member_id: member_id, salary_month: salary_month}

    case MemberPayrollInput.list(identity, scope: scope) do
      {:ok, []} ->
        MemberPayrollInput.create(Map.merge(identity, incoming), scope: scope)

      {:ok, [existing]} ->
        MemberPayrollInput.update(
          existing,
          Map.merge(stale_balances(existing, incoming), incoming),
          scope: scope
        )

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Prior balances cover the calendar year of the payout date, so they do not carry over
  # when a document moves the payout to another year. A row without a payout date is taken
  # to describe the year of its salary month.
  defp stale_balances(existing, incoming) do
    year = (existing.payout_date || existing.salary_month).year

    case Ash.Type.cast_input(:date, incoming[:payout_date]) do
      {:ok, %Date{year: new_year}} when new_year != year ->
        %{prior_taxable_income: nil, prior_social_base: nil, prior_exempt_income: nil}

      _same_year_or_no_date ->
        %{}
    end
  end
end
