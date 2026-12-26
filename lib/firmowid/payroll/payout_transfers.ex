defmodule Firmowid.Payroll.PayoutTransfers do
  @moduledoc "The transfers that pay the employees for a month, for the company's payment file."

  alias Firmowid.Finances
  alias Firmowid.Finances.PaymentFile
  alias Firmowid.Payroll
  alias Firmowid.Scope

  @typedoc "A transfer with its employee."
  @type t :: %{
          id: Ash.UUID.t(),
          transfer: PaymentFile.transfer(),
          skip_reason: PaymentFile.skip_reason() | :already_paid | {:not_calculated, map()} | nil
        }

  @doc """
  Returns the transfers of everyone with a salary in the month, by name.

  Only a payout Firmowid calculated in full has an amount: an estimate never does.
  """
  @spec list(Date.t(), Scope.t()) :: [t()]
  def list(month, scope) do
    paid =
      %{salary_month: month}
      |> Finances.list_transactions!(scope: scope)
      |> MapSet.new(& &1.salary_member_id)

    %{active_at: Date.end_of_month(month)}
    |> Payroll.list_salaries!(load: [:member, monthly_payout: [month: month]], scope: scope)
    |> Enum.filter(&Payroll.paid_in_month?(&1.member, month))
    |> Enum.map(fn %{member: member, monthly_payout: payout} ->
      transfer =
        PaymentFile.transfer(%{
          amount: amount(payout),
          title: "Wynagrodzenie za " <> Calendar.strftime(month, "%m/%Y"),
          account: member.bank_account_number,
          recipient: member.name
        })

      %{
        id: member.id,
        transfer: transfer,
        skip_reason:
          cond do
            member.id in paid -> :already_paid
            is_nil(amount(payout)) -> {:not_calculated, payout}
            true -> transfer.skip_reason
          end
      }
    end)
    |> Enum.sort_by(&String.downcase(&1.transfer.recipient))
  end

  defp amount(%{status: :calculated, result: %{amount: %Money{} = amount}}), do: amount
  defp amount(_payout), do: nil
end
