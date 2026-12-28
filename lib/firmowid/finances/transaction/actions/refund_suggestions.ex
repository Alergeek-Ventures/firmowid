defmodule Firmowid.Finances.Transaction.Actions.RefundSuggestions do
  @moduledoc """
  Finds the overpaid incoming transfers a pending outgoing one may give back.

  The payer has to be who gets the money now, by account or by name, and the overpayment has to
  cover it. An overpayment of exactly this amount comes first, then the newest.
  """

  use Ash.Resource.Actions.Implementation

  alias Firmowid.Finances
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.Transaction
  alias Firmowid.Scope

  require Ash.Query

  @impl true
  def run(input, _opts, context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    with {:ok, refund} <-
           Finances.get_transaction(input.arguments.transaction_id,
             load: [:reconciliation_status],
             scope: scope
           ) do
      if refund.reconciliation_status == :pending and Money.negative?(refund.amount),
        do: {:ok, suggestions(refund, scope)},
        else: {:ok, []}
    end
  end

  defp suggestions(refund, scope) do
    amount = Money.abs(refund.amount)

    %{date_to: refund.booking_date, currency: to_string(amount.currency)}
    |> Finances.list_transactions!(
      query: Ash.Query.filter(Transaction, overpaid?),
      load: [:unassigned_amount],
      scope: scope
    )
    |> Enum.filter(&(same_party?(&1, refund) and Money.compare!(&1.unassigned_amount, amount) != :lt))
    |> Enum.sort_by(&{not Money.equal?(&1.unassigned_amount, amount), -Date.to_gregorian_days(&1.booking_date), &1.id})
    |> Enum.map(
      &%{
        transaction_id: &1.id,
        booking_date: &1.booking_date,
        counterparty_name: &1.debtor_name,
        title: &1.remittance_information_unstructured,
        amount: &1.amount,
        overpayment: &1.unassigned_amount
      }
    )
  end

  defp same_party?(overpaid, refund) do
    account = AccountNumber.key(refund.creditor_account)

    (account != nil and account == AccountNumber.key(overpaid.debtor_account)) or
      (name(refund.creditor_name) != "" and
         name(refund.creditor_name) == name(overpaid.debtor_name))
  end

  defp name(name), do: (name || "") |> String.downcase() |> String.replace(~r/[^\p{L}\p{N}]/u, "")
end
