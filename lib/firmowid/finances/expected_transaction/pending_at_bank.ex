defmodule Firmowid.Finances.ExpectedTransaction.PendingAtBank do
  @moduledoc """
  Keeps the transfers a bank has not booked yet as expected transactions.

  Such a transfer often has no identifier and returns under a new one once booked, so nothing is
  compared: each synchronization replaces all of the account's with what the bank reports now. One
  that was booked or withdrawn is no longer reported, so it disappears.
  """

  alias Firmowid.Finances
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.DuplicateTransactionMatcher
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.TransactionDirection
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  require Ash.Query

  @doc """
  Leaves out the pending transfers, as GoCardless sends them, that the same answer also has as booked.
  Only an identifier tells: two equal transfers of one day may well be two payments. The bank's own one
  may cover several payments, such as a transfer and its fee, so there the amount has to be the same too.
  """
  @spec without_booked([map()], [map()], BankAccount.t()) :: [map()]
  def without_booked(pending, booked, bank_account) do
    booked_ids = booked |> Enum.flat_map(&ids(&1, bank_account)) |> MapSet.new()

    Enum.reject(pending, fn transfer ->
      Enum.any?(ids(transfer, bank_account), &MapSet.member?(booked_ids, &1))
    end)
  end

  defp ids(transfer, bank_account) do
    internal_id = text(transfer["internalTransactionId"])

    bank_id =
      if DuplicateTransactionMatcher.transaction_id_identifies_booking?(bank_account.institution_id),
        do: text(transfer["transactionId"])

    if(internal_id, do: [internal_id], else: []) ++
      if(bank_id, do: [{bank_id, amount(transfer["transactionAmount"])}], else: [])
  end

  # A bank may write one amount as 100.0 and as 100.00.
  defp amount(%{"amount" => amount, "currency" => currency} = written) when is_binary(amount) do
    case Decimal.parse(String.replace(amount, ",", "")) do
      {number, _rest} -> {currency, Decimal.normalize(number)}
      :error -> written
    end
  end

  defp amount(written), do: written

  @doc "Replaces the account's pending transfers with the given ones, as `TransactionParser` returns them."
  @spec replace([map()], BankAccount.t(), Scope.t()) :: :ok | {:error, term()}
  def replace(transfers, bank_account, scope) do
    query = Ash.Query.filter(ExpectedTransaction, bank_account_id == ^bank_account.id)
    options = [return_errors?: true, notify?: true]

    with %{status: :success} <-
           Finances.destroy_expected_transaction(query, scope: scope, bulk_options: options),
         %{status: :success} <-
           transfers
           |> Enum.map(&attributes(&1, bank_account))
           |> Finances.create_pending_expected_transaction(scope: scope, bulk_options: options) do
      :ok
    else
      %{errors: errors} -> {:error, Ash.Error.to_error_class(errors)}
    end
  end

  defp attributes(transfer, bank_account) do
    direction = TransactionDirection.direction(transfer, bank_account.iban)
    amount = Money.abs(transfer.amount)
    party = if direction == :income, do: transfer.debtor_name, else: transfer.creditor_name

    %{
      bank_account_id: bank_account.id,
      # Before booking a bank may give no date at all.
      date: DuplicateTransactionMatcher.replay_reference_date(transfer) || LocalDate.today(),
      amount: if(direction == :income, do: amount, else: Money.negate!(amount)),
      # The same words as for a booked transaction whose party is unknown.
      counterparty_name: if(text(party) in [nil, "N/A"], do: "Transakcja bankowa", else: text(party)),
      description: text(transfer[:remittance_information_unstructured]) || "Bez tytułu"
    }
  end

  defp text(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      text -> text
    end
  end

  defp text(_value), do: nil
end
