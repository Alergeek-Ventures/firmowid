defmodule Firmowid.Finances.Changes.ConnectRefund do
  @moduledoc """
  Validates linking an outgoing transfer to the overpaid incoming one it gives money back from.

  The overpaid transfer has to have at least as much left, in the same currency. It is locked, so
  the same money is not given back twice or assigned to an invoice meanwhile. Repeating an existing
  link succeeds without changes; a transfer matched to anything else is refused.
  """

  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Finances
  alias Firmowid.Scope

  @impl true
  def change(changeset, _opts, context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    Ash.Changeset.before_action(changeset, fn changeset ->
      refunded_id = Ash.Changeset.get_attribute(changeset, :refunded_transaction_id)

      case conflict(changeset.data.id, refunded_id, scope) do
        nil ->
          changeset

        message ->
          Ash.Changeset.add_error(changeset, field: :refunded_transaction_id, message: message)
      end
    end)
  end

  defp conflict(id, refunded_id, scope) do
    refund = Finances.get_transaction!(id, load: [:reconciliation_status], scope: scope)

    cond do
      refund.refunded_transaction_id == refunded_id ->
        nil

      refund.reconciliation_status == :skipped ->
        gettext_noop("The transaction is skipped. Restore it for matching first.")

      refund.reconciliation_status == :matched ->
        gettext_noop("The transaction is already matched. Unlink it first.")

      covered?(refund.amount, overpaid(refunded_id, scope)) ->
        nil

      true ->
        gettext_noop("The transfer you chose has no such overpayment left.")
    end
  end

  defp covered?(_amount, nil), do: false

  defp covered?(amount, %{unassigned_amount: left}) do
    Money.negative?(amount) and amount.currency == left.currency and
      Money.compare!(Money.abs(amount), left) != :gt
  end

  # Postgres cannot lock a row together with the joins its calculations need.
  defp overpaid(id, scope) do
    with [_locked] <-
           Finances.list_transactions!(%{ids: [id]}, query: [lock: :for_update], scope: scope),
         %{overpaid?: true} = transaction <-
           Finances.get_transaction!(id, load: [:unassigned_amount, :overpaid?], scope: scope) do
      transaction
    else
      _missing_or_not_overpaid -> nil
    end
  end
end
