defmodule Firmowid.Payroll.Changes.SyncUserBankAccount do
  @moduledoc """
  After an employment contract document is recorded, syncs the employee bank account number
  extracted from it onto the member profile, with the date it came in. A contract older than
  the one in force leaves the account alone.

  The contract is already saved, so a number the profile refuses is left out and
  reported (`Degradation`): the payroll transfer would otherwise go to the old account
  unnoticed.
  """

  use Ash.Resource.Change

  alias Firmowid.Core
  alias Firmowid.Degradation
  alias Firmowid.Payroll.Changes.RecordContractRate

  @impl true
  def change(changeset, _opts, context) do
    bank_account_number = Ash.Changeset.get_argument(changeset, :bank_account_number)

    Ash.Changeset.after_transaction(changeset, fn _changeset, result ->
      with {:ok, contract} <- result,
           do: sync_bank_account(contract, bank_account_number, context)

      result
    end)
  end

  defp sync_bank_account(contract, extracted, context) do
    opts = update_opts(context, contract)

    if blank?(extracted) or RecordContractRate.newer_start(contract, opts) do
      contract
    else
      write_bank_account(contract, extracted, opts)
    end
  end

  defp write_bank_account(contract, bank_account_number, opts) do
    with {:ok, %{member: member}} <- Ash.load(contract, :member, opts),
         {:ok, _member} <-
           Core.update_member_profile(
             member,
             %{bank_account_number: bank_account_number},
             Keyword.put(opts, :private_arguments, %{bank_account_document_on: Date.utc_today()})
           ) do
      contract
    else
      {:error, reason} ->
        Degradation.report(reason, :contract_bank_account)
        contract
    end
  end

  defp blank?(nil), do: true
  defp blank?(value), do: String.trim(value) == ""

  defp update_opts(context, contract) do
    context
    |> Ash.Context.to_opts()
    |> Keyword.take([:actor, :tenant, :authorize?, :tracer])
    |> Keyword.put(:tenant, contract.organization_id)
  end
end
