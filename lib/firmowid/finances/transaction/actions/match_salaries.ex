defmodule Firmowid.Finances.Transaction.Actions.MatchSalaries do
  @moduledoc """
  Links the pending transfers that can only be one employee's salary, without asking anyone.

  A wrong link costs far more than a missing one, so every condition has to hold and any doubt
  leaves the transfer among the suggestions of `SalarySuggestions`:

    * the recipient's account belongs to exactly one employee: it is the stored one or, without a
      stored one, the only account their linked salaries went to, at least one of them linked by a
      person, and the recipient has the employee's full name,
    * nobody sends invoices from that account, and no unpaid invoice has the same account or amount
      or would be linked to the transfer by invoice matching, so it does not matter which runs first,
    * the amount is exactly the month's gross or estimated take-home pay, with the hours submitted,
    * the month is the one the title names or, when it names none, the expected one, and then no
      other unpaid month of the employee has the same amount, its hours submitted or not,
    * the title says nothing else, such as a trip, an advance, a bonus or a part of the pay,
    * no other pending transfer could pay the same salary,
    * nobody has ever unlinked a salary from the transfer.

  Only transfers booked since `booked_from` are linked, so a deploy or a newly connected bank does
  not settle years of old transfers.
  """

  use Ash.Resource.Actions.Implementation

  alias Firmowid.Core.Member
  alias Firmowid.Events
  alias Firmowid.Finances
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.PersonName
  alias Firmowid.Finances.SalaryTitle
  alias Firmowid.Finances.Transaction
  alias Firmowid.Finances.Transaction.Actions.SalarySuggestions
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.Certainty
  alias Firmowid.Scope

  require Ash.Query

  # Salaries are suggested up to six months back, so an older transfer is no rival, and one that
  # nothing settled in that time waits for a person instead of being checked for ever.
  @window [month: -6]

  @impl true
  def run(input, _opts, context) do
    scope = Scope.new!(context.actor, context.tenant)
    transfers = employee_transfers(rivals_from(input.arguments.booked_from), scope)
    linked_from = linked_from(transfers, input.arguments.booked_from)

    transfers
    |> Enum.reject(fn {transaction, _owner} ->
      Date.before?(transaction.booking_date, rivals_from(linked_from))
    end)
    |> Enum.flat_map(fn {transaction, owner} ->
      {certainty, months} = salary_months(transaction, owner, scope)
      for month <- months, do: {{owner.id, month}, {certainty, transaction}}
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.flat_map(fn
      {salary, [{:certain, transaction}]} -> [{transaction, salary}]
      {_salary, _rivals_or_doubtful} -> []
    end)
    |> Enum.reject(fn {transaction, _salary} ->
      Date.before?(transaction.booking_date, linked_from)
    end)
    |> reject_invoiced(scope)
    |> reject_linked_before(scope)
    |> Enum.each(fn {transaction, salary} -> link(transaction, salary, scope) end)
  end

  # Whole months, as the suggestions count them.
  defp rivals_from(date), do: date |> Date.shift(@window) |> Date.beginning_of_month()

  defp linked_from([], booked_from), do: booked_from

  defp linked_from(transfers, booked_from) do
    newest =
      transfers
      |> Enum.map(fn {transaction, _owner} -> transaction.booking_date end)
      |> Enum.max(Date)

    Enum.max([booked_from, Date.shift(newest, @window)], Date)
  end

  # The pending transfers to an account that belongs to one employee, with that employee.
  defp employee_transfers(booked_from, scope) do
    owners = account_owners(scope)

    if owners == %{} do
      []
    else
      for transaction <-
            Finances.list_transactions!(
              %{reconciliation: :pending, currency: "PLN", date_from: booked_from},
              load: [:direction],
              scope: scope
            ),
          transaction.direction == :expense,
          owner = owners[AccountNumber.key(transaction.creditor_account)],
          do: {transaction, owner}
    end
  end

  # A stored account decides alone. One known only from earlier links needs the full name as well;
  # without it the transfer is still a rival.
  defp recipient?(%{stored?: true}, _transaction), do: true

  defp recipient?(%{name: name}, transaction),
    do: PersonName.match_rank(name, PersonName.parts(transaction.creditor_name)) == 2

  defp account_owners(scope) do
    members = Member.list!(query: [select: [:id, :name, :bank_account_number]], scope: scope)
    paid = paid_accounts(scope)

    accounts =
      for member <- members,
          account <- accounts(member, paid),
          do: {account.key, Map.merge(account, member_facts(member))}

    # An account of two employees tells nothing about either.
    for {key, [%{trusted?: true} = owner]} <- Enum.group_by(accounts, &elem(&1, 0), &elem(&1, 1)),
        into: %{},
        do: {key, owner}
  end

  defp member_facts(member), do: %{id: member.id, name: member.name}

  # Every account seen for the employee, and whether it alone is enough to know them by.
  defp accounts(member, paid) do
    stored = AccountNumber.key(member.bank_account_number)
    seen = Map.get(paid, member.id, %{})

    for key <- Enum.uniq(List.wrap(stored) ++ Map.keys(seen)) do
      %{
        key: key,
        stored?: key == stored,
        trusted?: key == stored or (is_nil(stored) and map_size(seen) == 1 and seen[key])
      }
    end
  end

  # The accounts each employee's linked salaries went to, with whether a person linked any of them:
  # the rule must not learn an account from its own links alone.
  defp paid_accounts(scope) do
    links =
      for transaction <-
            Finances.list_transactions!(%{salary_assigned: true},
              load: [:salary_linked_automatically?],
              scope: scope
            ),
          transaction.salary_member_id,
          key = AccountNumber.key(transaction.creditor_account),
          do: {transaction.salary_member_id, key, transaction.salary_linked_automatically? != true}

    links
    |> Enum.group_by(&elem(&1, 0))
    |> Map.new(fn {member_id, links} ->
      {member_id,
       Enum.reduce(links, %{}, fn {_id, key, person?}, seen ->
         Map.update(seen, key, person?, &(&1 or person?))
       end)}
    end)
  end

  # A pending transfer that was once linked to a salary was unlinked by a person.
  defp reject_linked_before([], _scope), do: []

  defp reject_linked_before(matches, scope) do
    linked_before =
      %{
        record_ids: Enum.map(matches, fn {transaction, _salary} -> transaction.id end),
        resource: Transaction,
        actions: [:connect_salary, :disconnect_salary]
      }
      |> Events.list_events!(scope: scope)
      |> MapSet.new(& &1.record_id)

    Enum.reject(matches, fn {transaction, _salary} ->
      MapSet.member?(linked_before, transaction.id)
    end)
  end

  # A person on the team may also be a contractor who sends invoices. Asked last, as a transfer that
  # may pay an invoice is still a rival for its salary.
  defp reject_invoiced([], _scope), do: []

  defp reject_invoiced(matches, scope) do
    paid_accounts =
      %{}
      |> Finances.list_transactions!(
        query:
          Transaction
          |> Ash.Query.filter(exists(cost_invoices, true) and not is_nil(creditor_account))
          |> Ash.Query.select([:creditor_account])
          |> Ash.Query.distinct([:creditor_account]),
        scope: scope
      )
      |> Enum.map(& &1.creditor_account)

    unpaid =
      Invoicing.list_cost_invoices!(%{reconciliation: :pending, merge_corrections: true},
        load: [:effective_account_number, :effective_amount],
        scope: scope
      )

    accounts =
      unpaid
      |> Enum.map(& &1.effective_account_number)
      |> Enum.concat(paid_accounts)
      |> MapSet.new(&AccountNumber.key/1)

    transactions = Enum.map(matches, fn {transaction, _salary} -> transaction end)

    certain_ids =
      for invoice <- unpaid,
          {transaction, score} <-
            InvoiceMatching.score_and_sort_transactions(invoice, transactions),
          Certainty.certain?(invoice, transaction, score),
          into: MapSet.new(),
          do: transaction.id

    Enum.reject(matches, fn {transaction, _salary} ->
      MapSet.member?(certain_ids, transaction.id) or
        MapSet.member?(accounts, AccountNumber.key(transaction.creditor_account)) or
        Enum.any?(unpaid, &same_amount?(&1.effective_amount, transaction.amount))
    end)
  end

  defp same_amount?(nil, _amount), do: false
  defp same_amount?(a, b), do: Money.equal?(Money.abs(a), Money.abs(b))

  # The one month the transfer certainly pays or, when that is not clear, all it may pay: those keep
  # another transfer from being linked to them.
  defp salary_months(transaction, owner, scope) do
    any = exact_months(transaction, owner, false, scope)
    expected = SalarySuggestions.expected_salary_month(transaction.booking_date)
    title = transaction.remittance_information_unstructured

    month =
      case SalaryTitle.month(title, transaction.booking_date, [
             owner.name,
             transaction.creditor_name
           ]) do
        :doubtful -> nil
        :none -> if any == [expected], do: expected
        month -> month
      end

    if recipient?(owner, transaction) and month in any and
         month in exact_months(transaction, owner, true, scope),
       do: {:certain, [month]},
       else: {:doubtful, any}
  end

  # The unpaid months whose salary is exactly the transfer.
  defp exact_months(transaction, owner, submitted_hours_only?, scope) do
    %{suggestions: suggestions} =
      Finances.suggest_transaction_salaries!(
        transaction.id,
        %{salary_member_id: owner.id, submitted_hours_only?: submitted_hours_only?},
        scope: scope
      )

    # A B2B contractor is paid for an invoice, which may still be on its way.
    for %{difference: difference, payout_variant: variant, month: month} <- suggestions,
        Money.zero?(difference) and variant != :b2b,
        do: month
  end

  defp link(transaction, {member_id, month}, scope) do
    Finances.connect_transaction_salary!(
      transaction,
      %{salary_member_id: member_id, salary_month: month},
      scope: scope,
      context: %{ash_events_metadata: %{source: :auto_match}}
    )
  end
end
