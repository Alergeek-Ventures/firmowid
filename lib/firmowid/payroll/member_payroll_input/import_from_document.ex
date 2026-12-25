defmodule Firmowid.Payroll.MemberPayrollInput.ImportFromDocument do
  @moduledoc "Imports known monthly payroll facts, keeping earlier values except for balances of another year."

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
        MemberPayrollInput.update(existing, incoming, scope: scope)

      {:error, reason} ->
        {:error, reason}
    end
  end
end
