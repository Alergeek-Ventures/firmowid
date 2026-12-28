defmodule Firmowid.Finances.Transaction.Actions.DelegationSuggestions do
  @moduledoc """
  Finds the unpaid advances and settlements of business trips that a transfer may pay, and names
  apart those that fit as well but another transfer already pays.

  A part of a trip is proposed when its amount equals the transfer, or when the other side of the
  transfer is the travelling employee, by account or by two words of the name: a shared first
  name or surname alone is not enough. The employee's transfer may differ from the expected
  amount, for example when a company card paid some of the costs, but one well above everything
  the trip costs is something else, such as a salary.
  """

  use Ash.Resource.Actions.Implementation

  alias Firmowid.Delegations
  alias Firmowid.Delegations.PerDiem
  alias Firmowid.Delegations.Settlement
  alias Firmowid.Finances
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.PersonName
  alias Firmowid.Scope

  @months_before 1
  @months_after 6
  @tolerance Decimal.new("1.2")

  @impl true
  def run(input, _opts, context) do
    scope = Scope.new!(context.actor, context.tenant)

    with {:ok, transaction} <-
           Finances.get_transaction(input.arguments.transaction_id,
             load: [:direction, :reconciliation_status],
             scope: scope
           ) do
      if transaction.reconciliation_status == :matched or
           Money.to_currency_code(transaction.amount) != :PLN,
         do: {:ok, %{suggestions: [], already_paid: []}},
         else: {:ok, suggestions(transaction, scope)}
    end
  end

  defp suggestions(transaction, scope) do
    paid = paid(scope)

    candidates =
      for delegation <- delegations(scope),
          in_window?(delegation, transaction.booking_date),
          payment <- Settlement.payments(delegation),
          payment.direction == transaction.direction,
          candidate <- candidate(delegation, payment, transaction),
          do: candidate

    {already_paid, unpaid} =
      candidates
      |> best_first()
      |> Enum.split_with(&MapSet.member?(paid, {&1.delegation_id, &1.payment}))

    %{suggestions: unpaid, already_paid: already_paid}
  end

  defp best_first(candidates) do
    candidates
    |> Enum.sort_by(
      fn {_rank, suggestion} -> Money.to_decimal(suggestion.difference) end,
      Decimal
    )
    |> Enum.sort_by(fn {rank, _suggestion} -> rank end, :desc)
    |> Enum.map(fn {_rank, suggestion} -> suggestion end)
  end

  # The employee's own transfer of the exact amount comes first, then any of that amount.
  defp candidate(delegation, payment, transaction) do
    amount = Money.abs(transaction.amount)
    person_rank = person_rank(delegation.member, other_side(transaction))
    exact? = Money.equal?(payment.amount, amount)

    if exact? or (person_rank > 0 and affordable?(amount, delegation, payment)) do
      [
        {{exact?, person_rank},
         %{
           delegation_id: delegation.id,
           payment: payment.kind,
           title: delegation.title,
           start_date: delegation.start_date,
           end_date: delegation.end_date,
           name: delegation.member.display_name,
           expected_amount: payment.amount,
           difference: Money.abs(Money.sub!(amount, payment.amount))
         }}
      ]
    else
      []
    end
  end

  defp delegations(scope) do
    Delegations.list_delegations!(%{statuses: Settlement.approved_statuses()},
      load: [:expenses, member: [:user, :display_name]],
      scope: scope
    )
  end

  defp paid(scope) do
    %{delegation_assigned: true}
    |> Finances.list_transactions!(scope: scope)
    |> MapSet.new(&{&1.delegation_id, &1.delegation_payment})
  end

  defp in_window?(delegation, booking_date) do
    first_day = Enum.min([delegation.command_date, delegation.start_date], Date)

    not Date.before?(booking_date, Date.shift(first_day, month: -@months_before)) and
      not Date.after?(booking_date, Date.shift(delegation.end_date, month: @months_after))
  end

  defp other_side(%{direction: :income} = transaction), do: {transaction.debtor_name, transaction.debtor_account}

  defp other_side(transaction), do: {transaction.creditor_name, transaction.creditor_account}

  defp person_rank(member, {name, account}) do
    account = AccountNumber.key(account)
    other_parts = PersonName.parts(name)

    cond do
      account != nil and account == AccountNumber.key(member.bank_account_number) -> 2
      Enum.count(PersonName.parts(member.name), &(&1 in other_parts)) >= 2 -> 1
      true -> 0
    end
  end

  # One transfer may pay the whole trip even when the order promised an advance.
  defp affordable?(amount, delegation, payment) do
    trip_cost = Settlement.total(delegation.expenses, PerDiem.for_delegation(delegation))

    limit =
      [payment.amount, trip_cost]
      |> Enum.reject(&is_nil/1)
      |> Enum.map(&Money.to_decimal/1)
      |> Enum.max(Decimal)
      |> Decimal.mult(@tolerance)

    not Decimal.gt?(Money.to_decimal(amount), limit)
  end
end
