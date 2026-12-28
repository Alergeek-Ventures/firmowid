defmodule Firmowid.Finances.Changes.ConnectDelegation do
  @moduledoc """
  Validates assigning a transfer to the advance or the settlement of a business trip.

  The amount may differ from the expected one, but the trip has to call for such a transfer in the
  same direction, and no other transfer may pay it already. Repeating an existing assignment
  succeeds without changes. The update only applies to a pending transaction or one already
  assigned to the same part of the trip, so a concurrent match cannot be overwritten.
  """

  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  import Ash.Expr

  alias Firmowid.Delegations
  alias Firmowid.Delegations.Settlement
  alias Firmowid.Finances
  alias Firmowid.Scope

  @impl true
  def change(changeset, _opts, context) do
    delegation_id = Ash.Changeset.get_attribute(changeset, :delegation_id)
    payment = Ash.Changeset.get_attribute(changeset, :delegation_payment)

    if delegation_id && payment do
      changeset
      |> Ash.Changeset.filter(
        expr(
          reconciliation_status == :pending or
            (delegation_id == ^delegation_id and delegation_payment == ^payment)
        )
      )
      |> Ash.Changeset.before_action(fn changeset ->
        scope = Scope.new!(context.actor, context.tenant)

        case conflict(changeset.data.id, delegation_id, payment, scope) do
          nil -> changeset
          message -> Ash.Changeset.add_error(changeset, field: :delegation_id, message: message)
        end
      end)
    else
      # The action requires both attributes and reports the missing one.
      changeset
    end
  end

  @doc """
  Why the transfer cannot be assigned to this part of the trip now, as a Gettext message, or `nil`.
  """
  @spec conflict(String.t(), String.t(), :advance | :settlement, Scope.t()) :: String.t() | nil
  def conflict(transaction_id, delegation_id, payment, scope) do
    transaction =
      Finances.get_transaction!(transaction_id,
        load: [:direction, :reconciliation_status],
        scope: scope
      )

    cond do
      transaction.delegation_id == delegation_id and transaction.delegation_payment == payment ->
        nil

      transaction.reconciliation_status == :skipped ->
        gettext_noop("The transaction is skipped. Restore it for matching first.")

      transaction.reconciliation_status == :matched ->
        gettext_noop("The transaction is already matched. Unlink it first.")

      Money.to_currency_code(transaction.amount) != :PLN ->
        gettext_noop("Only a PLN transfer can settle a business trip.")

      true ->
        payment_conflict(transaction, delegation_id, payment, scope)
    end
  end

  defp payment_conflict(transaction, delegation_id, payment, scope) do
    delegation =
      Delegations.get_delegation!(delegation_id,
        load: [:expenses],
        not_found_error?: false,
        scope: scope
      )

    expected = delegation && Enum.find(Settlement.payments(delegation), &(&1.kind == payment))
    paying = Finances.list_transactions!(%{delegation_id: delegation_id}, scope: scope)

    cond do
      is_nil(delegation) ->
        gettext_noop("The business trip was not found in the organization.")

      is_nil(expected) or expected.direction != transaction.direction ->
        gettext_noop("The business trip does not expect such a transfer.")

      Enum.any?(paying, &(&1.delegation_payment == payment)) ->
        gettext_noop("Another transaction already pays this part of the business trip.")

      true ->
        nil
    end
  end
end
