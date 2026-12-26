defmodule Firmowid.Finances.Changes.ConnectSalary do
  @moduledoc """
  Validates a salary assignment against current tenant-owned payroll and transaction data.

  The person is the organization member, so a salary stays assignable after the member's
  account is closed. A caller that names only the account (the assistant's older tool
  contract) has it resolved to the member in the current organization.

  Repeating an existing assignment succeeds without changes. The update only applies to a pending transaction
  or one already assigned to the same salary, so a concurrent assignment cannot be overwritten.
  """

  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  import Ash.Expr

  alias Ash.Error.Changes.InvalidAttribute
  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Scope

  @impl true
  def change(changeset, _opts, context) do
    scope = Scope.new!(context.actor, context.tenant)
    month = Ash.Changeset.get_attribute(changeset, :salary_month)

    case member(changeset, scope) do
      {:ok, member} ->
        changeset
        |> Ash.Changeset.force_change_attribute(:salary_member_id, member.id)
        |> Ash.Changeset.force_change_attribute(:salary_user_id, member.user_id)
        |> Ash.Changeset.filter(updatable(changeset, member.id, month))
        |> Ash.Changeset.before_action(fn changeset ->
          case conflict(changeset.data.id, member, month, scope) do
            nil ->
              changeset

            {message, vars} ->
              Ash.Changeset.add_error(
                changeset,
                InvalidAttribute.exception(
                  field: :salary_month,
                  message: message,
                  vars: vars
                )
              )

            message ->
              Ash.Changeset.add_error(changeset, field: :salary_month, message: message)
          end
        end)

      :error ->
        Ash.Changeset.add_error(
          changeset,
          InvalidAttribute.exception(
            field: :salary_month,
            message: gettext_noop("The employee was not found in the organization.")
          )
        )
    end
  end

  defp member(changeset, scope) do
    named_member_id =
      if named_person?(changeset, :salary_member_id),
        do: Ash.Changeset.get_attribute(changeset, :salary_member_id)

    cond do
      is_binary(named_member_id) ->
        member_by_id(named_member_id, scope)

      named_person?(changeset, :salary_user_id) ->
        member_from_user(changeset, scope)

      true ->
        case Ash.Changeset.fetch_change(changeset, :salary_member_id) do
          {:ok, member_id} when is_binary(member_id) -> member_by_id(member_id, scope)
          _unchanged_or_nil -> :error
        end
    end
  end

  # Resolve only what the caller named: the transaction's current assignment is
  # not a request, so it must not make an old account-only call pass silently.
  # `params` records a repeated value that the changeset no longer treats as a change.
  defp named_person?(changeset, attribute) do
    Map.has_key?(changeset.params, attribute) or
      Map.has_key?(changeset.params, Atom.to_string(attribute))
  end

  defp member_by_id(member_id, scope) do
    case Core.get_member(member_id, scope: scope, not_found_error?: false) do
      {:ok, %{} = member} -> {:ok, member}
      _missing -> :error
    end
  end

  defp member_from_user(changeset, scope) do
    user_id =
      case Ash.Changeset.fetch_change(changeset, :salary_user_id) do
        {:ok, user_id} -> user_id
        :error -> Ash.Changeset.get_attribute(changeset, :salary_user_id)
      end

    if is_binary(user_id) do
      case Core.get_org_user(%{id: user_id},
             scope: scope,
             load: [:member],
             not_found_error?: false
           ) do
        {:ok, %{member: %{} = member}} -> {:ok, member}
        _missing -> :error
      end
    else
      :error
    end
  end

  # Automatic matching must not take over a link a person made meanwhile.
  defp updatable(%{context: %{ash_events_metadata: %{source: :auto_match}}}, _member_id, _month),
    do: expr(reconciliation_status == :pending)

  defp updatable(_changeset, member_id, month) when is_binary(member_id) and is_struct(month, Date) do
    expr(
      reconciliation_status == :pending or
        (salary_member_id == ^member_id and salary_month == ^month)
    )
  end

  defp updatable(_changeset, _member_id, _month), do: expr(reconciliation_status == :pending)

  defp conflict(transaction_id, member, %Date{day: 1} = month, scope) do
    transaction = Finances.get_transaction!(transaction_id, scope: scope)

    cond do
      transaction.salary_member_id == member.id and transaction.salary_month == month ->
        nil

      transaction.salary_month ->
        {gettext_noop("The transaction already pays the salary of %{month}. Unlink it first."),
         [month: Date.to_iso8601(transaction.salary_month)]}

      transaction.skip_invoicing ->
        gettext_noop("The transaction is skipped. Restore it for matching first.")

      true ->
        transaction_id
        |> Finances.suggest_transaction_salaries!(
          %{salary_member_id: member.id, salary_month: month, submitted_hours_only?: false},
          scope: scope
        )
        |> reason_message(member.id, month, scope)
    end
  end

  defp conflict(_transaction_id, _member, _month, _scope),
    do: gettext_noop("The salary cannot be assigned to this transaction.")

  defp reason_message(%{suggestions: [_ | _]}, _member_id, _month, _scope), do: nil

  defp reason_message(%{reason: :salaries_already_paid}, member_id, month, scope) do
    [paying] =
      Finances.list_transactions!(%{salary_member_id: member_id, salary_month: month},
        scope: scope
      )

    {gettext_noop("The salary is already paid by transaction %{id}."), [id: paying.id]}
  end

  defp reason_message(%{reason: :not_outgoing_pln}, _member_id, _month, _scope),
    do: gettext_noop("Only an outgoing PLN transfer can pay a salary.")

  defp reason_message(%{reason: :transaction_matched}, _member_id, _month, _scope),
    do: gettext_noop("The transaction is already matched. Unlink it first.")

  defp reason_message(%{reason: :month_out_of_range}, _member_id, _month, _scope),
    do: gettext_noop("The salary month must fall within six months before the transfer.")

  defp reason_message(%{reason: :no_salaries}, _member_id, _month, _scope),
    do: gettext_noop("The employee has no salary rate in this month.")

  defp reason_message(%{reason: :amount_out_of_range}, _member_id, _month, _scope),
    do: gettext_noop("The transfer amount differs from the expected salary by more than 20% (at least 1000 PLN).")
end
