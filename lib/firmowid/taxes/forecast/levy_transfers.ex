defmodule Firmowid.Taxes.Forecast.LevyTransfers do
  @moduledoc """
  Finds the transfer that pays each expected tax or ZUS payment, for the inbox, which offers the
  pair to confirm, and for `Firmowid.Taxes.TaxYear.Actions.PaymentsOfMonth`.

  A transfer to the tax office or ZUS names what it pays, so it is told by the kind and period
  (`Firmowid.Taxes.Forecast.Payments.period_key/1`); the amount only tells apart those of several
  owners. One whose title does not tell the period is no expected payment's.
  """
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Taxes.Forecast.Payments

  @doc """
  The transfer booked until `today` of each payment in `levies`, by the payment's id; a payment
  without one is left out. `levies` are unfulfilled expectations of the tax forecast, the earliest
  first, and `refused` holds the ids (`match_id/2`) of the pairs a person said do not belong together.
  """
  @spec match([ExpectedTransaction.t()], MapSet.t(String.t()), Ash.Scope.t(), Date.t()) ::
          %{String.t() => Transaction.t()}
  def match([], _refused, _scope, _today), do: %{}

  def match(levies, refused, scope, today) do
    # One a person put off may have been paid around the day it had before.
    first =
      levies
      |> Enum.flat_map(&[&1.date, &1.automatic_date])
      |> Enum.reject(&is_nil/1)
      |> Enum.min(Date)

    transfers =
      [:taxes, :payroll]
      |> Enum.flat_map(&Payments.transfers_to(&1, Date.shift(first, month: -1), today, scope: scope))
      |> Ash.load!([:creditor_name, :reconciliation_status, :bank_account], scope: scope)
      # One skipped in the list of transactions, as it has no invoice, pays the tax all the same.
      |> Enum.reject(&(&1.reconciliation_status == :matched))
      |> Enum.group_by(&Payments.period_key/1)

    {paid, _left} =
      Enum.reduce(levies, {%{}, transfers}, fn expected, {paid, transfers} ->
        key = expected.forecast_key |> String.split(":") |> Enum.take(2) |> Enum.join(":")

        transfers
        |> Map.get(key, [])
        |> Enum.reject(&MapSet.member?(refused, match_id(expected.id, &1)))
        |> Enum.min_by(&amount_difference(&1, expected), Decimal, fn -> nil end)
        |> case do
          nil ->
            {paid, transfers}

          transfer ->
            {Map.put(paid, expected.id, transfer), Map.update!(transfers, key, &List.delete(&1, transfer))}
        end
      end)

    paid
  end

  @doc "The id of the inbox item that offers the transfer for the expected payment."
  @spec match_id(String.t(), Transaction.t()) :: String.t()
  def match_id(expected_id, transaction), do: "expected-match-#{expected_id}-#{transaction.id}"

  defp amount_difference(transaction, expected) do
    transaction.amount
    |> Money.to_decimal()
    |> Decimal.sub(Money.to_decimal(expected.amount))
    |> Decimal.abs()
  end
end
