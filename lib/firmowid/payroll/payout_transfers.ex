defmodule Firmowid.Payroll.PayoutTransfers do
  @moduledoc """
  The transfers of one month's payouts to employees, for one file imported into the bank.

  Only a payout Firmowid calculated completely gets an amount; estimates never do.
  """

  alias Firmowid.Finances
  alias Firmowid.Finances.BatchTransfer
  alias Firmowid.Payroll
  alias Firmowid.Scope

  @typedoc "`missing` names the facts the payout still needs to be calculated, never their values."
  @type entry :: %{
          transfer: BatchTransfer.t(),
          member_id: Ash.UUID.t(),
          archived?: boolean(),
          missing: [atom()]
        }

  @doc "Lists the payouts of everyone with a salary in `month`, by name."
  @spec list(Date.t(), Scope.t()) :: [entry()]
  def list(month, scope) do
    month = Date.beginning_of_month(month)

    paid =
      %{salary_month: month}
      |> Finances.list_transactions!(scope: scope)
      |> MapSet.new(& &1.salary_member_id)

    %{active_at: Date.end_of_month(month)}
    |> Payroll.list_salaries!(load: [:member, monthly_payout: [month: month]], scope: scope)
    |> Enum.filter(&Payroll.paid_in_month?(&1.member, month))
    |> Enum.map(fn %{member: member} = salary ->
      payout = ask_for_gross(salary.monthly_payout)

      %{
        member_id: member.id,
        archived?: not is_nil(member.archived_at),
        missing: payout.missing,
        transfer: transfer(member, payout, month, MapSet.member?(paid, member.id))
      }
    end)
    |> Enum.sort_by(&{String.downcase(&1.transfer.recipient || ""), &1.member_id})
  end

  # A rate changed during the month is all that stands in the way: as on the profile, the gross
  # is missing and typing it there settles the payout.
  defp ask_for_gross(%{unsupported: [:rate_change], missing: missing} = payout),
    do: %{payout | status: :incomplete, missing: Enum.uniq(missing ++ [:gross])}

  defp ask_for_gross(payout), do: payout

  defp transfer(member, payout, month, paid?) do
    amount = payout.result && payout.result.amount

    BatchTransfer.new(%{
      id: member.id,
      recipient: member.name,
      account: member.bank_account_number,
      amount: amount,
      title: title(month),
      skip_reason: skip_reason(payout.status, paid?)
    })
  end

  defp skip_reason(_status, true), do: :already_paid
  defp skip_reason(:calculated, false), do: nil
  defp skip_reason(:unsupported, false), do: :payout_unsupported
  defp skip_reason(_status, false), do: :payout_incomplete

  # The title goes to a Polish bank, whatever language the user works in.
  defp title(month), do: "Wynagrodzenie za #{Calendar.strftime(month, "%m.%Y")}"
end
