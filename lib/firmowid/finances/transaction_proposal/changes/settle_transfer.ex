defmodule Firmowid.Finances.TransactionProposal.Changes.SettleTransfer do
  @moduledoc """
  Gives the transfer the proposed answer (`operation: :apply`) or takes it back (`operation: :undo`),
  in one database transaction with the proposal and through the actions a person uses by hand, so their
  policies and checks decide.

  What the proposal rests on is read again under locks. When it no longer holds, for instance because
  somebody settled the transfer meanwhile, nothing changes and the error is a `StaleRecord`.
  """
  use Ash.Resource.Change

  alias Ash.Changeset
  alias Ash.Error.Changes.StaleRecord
  alias Firmowid.Core.Member
  alias Firmowid.Finances
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.Transaction.Actions.SalarySuggestions
  alias Firmowid.Finances.TransactionProposal.Changes.DescribeTransfer
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Scope

  @skipping [:tax, :own_transfer, :no_invoice]

  @impl true
  def change(changeset, [operation: operation], context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}

    Changeset.before_action(changeset, fn changeset ->
      with {:ok, proposal, transfer} <- lock(changeset.data, scope),
           {:ok, attributes} <- settle(operation, proposal, transfer, scope) do
        Changeset.force_change_attributes(
          changeset,
          Map.put_new(attributes, :batch_id, Changeset.get_argument(changeset, :batch_id))
        )
      else
        :stale ->
          Changeset.add_error(changeset, StaleRecord.exception(resource: changeset.resource))

        {:error, error} ->
          Changeset.add_error(changeset, error)
      end
    end)
  end

  # The transfer and the invoice first, as whatever links them does, and the proposal last. The
  # invoice cannot have changed since the proposal was read: then the proposal would have a new id.
  # Nor may it have been applied or undone since: that is another decision than the one the caller saw.
  defp lock(%{transaction_id: transaction_id, state: state, batch_id: batch_id} = proposal, scope) do
    with :ok <- Invoicing.lock_for_linking(transaction_id, invoice_refs(proposal), scope),
         {:ok, %{state: ^state, batch_id: ^batch_id} = locked} <-
           Finances.get_transaction_proposal(proposal.id,
             query: [lock: :for_update],
             scope: scope
           ),
         {:ok, transfer} <-
           Finances.get_transaction(transaction_id,
             load: [:reconciliation_status, :cost_invoices, :sales_invoices],
             scope: scope
           ) do
      {:ok, locked, transfer}
    else
      {:ok, _gone_or_changed} -> :stale
      {:error, error} -> {:error, error}
    end
  end

  defp invoice_refs(%{cost_invoice_id: id}) when is_binary(id), do: [cost: id]
  defp invoice_refs(%{sales_invoice_id: id}) when is_binary(id), do: [sales: id]
  defp invoice_refs(_proposal), do: []

  defp settle(:apply, %{state: :pending} = proposal, %{reconciliation_status: :pending} = transfer, scope) do
    if DescribeTransfer.current?(proposal, transfer) do
      with {:ok, linked} <- answer(proposal, transfer, scope),
           do: {:ok, Map.put(linked, :state, :applied)}
    else
      :stale
    end
  end

  defp settle(:undo, %{state: :applied} = proposal, transfer, scope) do
    with {:ok, _transfer} <- take_back(proposal, transfer, scope),
         do: {:ok, %{state: :pending, batch_id: nil, salary_member_id: nil, salary_month: nil}}
  end

  defp settle(_operation, _proposal, _transfer, _scope), do: :stale

  defp answer(%{kind: kind}, transfer, scope) when kind in @skipping do
    with {:ok, _skipped} <- Finances.skip_transaction_for_matching(transfer, scope: scope),
         do: {:ok, %{}}
  end

  defp answer(%{kind: :connect_invoice} = proposal, transfer, scope) do
    with {:ok, invoice, connect} <- invoice(proposal, scope),
         true <- InvoiceMatching.takes_transfer?(invoice, transfer, scope),
         false <- [invoice] |> Refusals.load(scope) |> Refusals.refused?(invoice, transfer),
         {:ok, _connected} <- connect.(invoice, [transfer.id], scope: scope) do
      {:ok, %{}}
    else
      {:error, error} -> {:error, error}
      _paid_or_refused -> :stale
    end
  end

  # A salary the amount does not tell for certain is left for the person to choose: the wrong one
  # would look paid and the right one unpaid, and nobody would be asked about either.
  defp answer(%{kind: :salary}, transfer, scope) do
    with [member] <- members_paid(transfer, scope),
         [%{month: month}] <- salaries(member, transfer, scope),
         salary = %{salary_member_id: member.id, salary_month: month},
         {:ok, _connected} <- Finances.connect_transaction_salary(transfer, salary, scope: scope) do
      {:ok, salary}
    else
      {:error, error} -> {:error, error}
      _none_or_several -> :stale
    end
  end

  # Nothing to do for the transfer: the invoice has to be found.
  defp answer(%{kind: :missing_invoice}, _transfer, _scope), do: :stale

  defp members_paid(%{creditor_account: account}, scope) do
    key = AccountNumber.key(account)

    Enum.filter(
      Member.list!(scope: scope),
      &(key != nil and AccountNumber.key(&1.bank_account_number) == key)
    )
  end

  defp salaries(member, transfer, scope) do
    %{suggestions: suggestions} =
      Finances.suggest_transaction_salaries!(transfer.id, %{salary_member_id: member.id}, scope: scope)

    Enum.filter(suggestions, &SalarySuggestions.within_tolerance?/1)
  end

  defp invoice(%{cost_invoice_id: id}, scope) when is_binary(id) do
    with {:ok, invoice} <-
           Invoicing.get_cost_invoice(id, load: [:reconciliation_status], scope: scope),
         do: {:ok, invoice, &Invoicing.connect_cost_invoice_transactions/3}
  end

  defp invoice(%{sales_invoice_id: id}, scope) do
    with {:ok, invoice} <-
           Invoicing.get_sales_invoice(id, load: [:reconciliation_status], scope: scope),
         do: {:ok, invoice, &Invoicing.connect_sales_invoice_transactions/3}
  end

  defp take_back(%{kind: kind}, %{reconciliation_status: :skipped} = transfer, scope) when kind in @skipping,
    do: Finances.restore_transaction_for_matching(transfer, scope: scope)

  defp take_back(%{kind: :connect_invoice, cost_invoice_id: id}, transfer, scope) when is_binary(id) do
    with %{} = invoice <- Enum.find(transfer.cost_invoices, :stale, &(&1.id == id)),
         do:
           Invoicing.disconnect_cost_invoice_transactions(
             invoice,
             [transfer.id],
             unlinking(scope)
           )
  end

  defp take_back(%{kind: :connect_invoice, sales_invoice_id: id}, transfer, scope) do
    with %{} = invoice <- Enum.find(transfer.sales_invoices, :stale, &(&1.id == id)),
         do:
           Invoicing.disconnect_sales_invoice_transactions(
             invoice,
             [transfer.id],
             unlinking(scope)
           )
  end

  defp take_back(
         %{kind: :salary, salary_member_id: member_id, salary_month: %Date{} = month},
         %{salary_member_id: member_id, salary_month: month} = transfer,
         scope
       ), do: Finances.disconnect_transaction_salary(transfer, scope: scope)

  defp take_back(_proposal, _changed_since, _scope), do: :stale

  # Unlinking says that the pair does not belong together. Undoing does not: rejecting the proposal does.
  defp unlinking(scope), do: [scope: scope, context: %{undoes_proposal?: true}]
end
