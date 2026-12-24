defmodule Firmowid.Delegations.Settlement do
  @moduledoc """
  What a business trip costs and which transfers settle it: the advance paid before the trip and,
  once the employee submits the settlement, the balance between the costs and that advance.
  """

  alias Firmowid.Delegations.Delegation
  alias Firmowid.Delegations.PerDiem

  @approved_statuses [:in_progress, :awaiting_signature, :submitted, :complete]
  @settled_statuses [:submitted, :complete]

  @type payment :: %{
          kind: :advance | :settlement,
          direction: :expense | :income,
          amount: Money.t()
        }

  @doc "Statuses of the trips an employer may already have paid something for."
  @spec approved_statuses() :: [atom()]
  def approved_statuses, do: @approved_statuses

  @doc """
  Lists the transfers the trip calls for, with positive amounts. An advance above the costs makes
  the settlement an `:income`: the employee returns the rest. The delegation needs its `expenses`.
  """
  @spec payments(Delegation.t()) :: [payment()]
  def payments(%Delegation{} = delegation), do: advance(delegation) ++ settlement(delegation)

  @doc "Sums the settled amounts, or returns `nil` while a foreign expense has no amount in PLN."
  @spec sum([map()]) :: Money.t() | nil
  def sum(expenses) do
    amounts = Enum.map(expenses, &settlement_amount/1)

    if Enum.all?(amounts, &(Money.to_currency_code(&1) == :PLN)) do
      Enum.reduce(amounts, Money.new(:PLN, 0), &Money.add!/2)
    end
  end

  @doc "Adds the per diem and lump sums to the expenses, while both totals are known."
  @spec total([map()], PerDiem.t() | nil) :: Money.t() | nil
  def total(expenses, per_diem) do
    case {sum(expenses), per_diem} do
      {nil, _per_diem} -> nil
      {expenses_total, nil} -> expenses_total
      {expenses_total, per_diem} -> Money.add!(expenses_total, per_diem.total)
    end
  end

  @doc "Returns the amount an expense is settled with."
  @spec settlement_amount(map()) :: Money.t()
  def settlement_amount(%{settlement_amount: %Money{} = amount}), do: amount
  def settlement_amount(expense), do: expense.expense_amount

  defp advance(%{status: status, advance_amount: amount}) when status in @approved_statuses do
    if Money.positive?(amount),
      do: [%{kind: :advance, direction: :expense, amount: amount}],
      else: []
  end

  defp advance(_delegation), do: []

  defp settlement(%{status: status} = delegation) when status in @settled_statuses do
    with %Money{} = total <- total(delegation.expenses, PerDiem.for_delegation(delegation)),
         balance = Money.sub!(total, delegation.advance_amount),
         false <- Money.zero?(balance) do
      direction = if Money.positive?(balance), do: :expense, else: :income
      [%{kind: :settlement, direction: direction, amount: Money.abs(balance)}]
    else
      _nothing_to_transfer -> []
    end
  end

  defp settlement(_delegation), do: []
end
