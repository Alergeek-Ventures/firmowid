defmodule FirmowidWeb.Transfers.Utilities.Batch do
  @moduledoc """
  What the page of a transfer batch works on: the transfers to choose from, the accounts to pay from
  and the file.
  """

  alias Firmowid.Finances
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.BatchTransfer
  alias Firmowid.Finances.ElixirFile
  alias Firmowid.Invoicing.CostInvoiceTransfers
  alias Firmowid.Payroll
  alias Firmowid.Payroll.PayoutTransfers
  alias Firmowid.Scope

  @typedoc "What the batch pays: open cost invoices, or a month's payouts to employees."
  @type kind :: :cost_invoices | :payouts

  @doc "The transfers of the batch with their reasons to be left out."
  @spec entries(kind(), Date.t(), Scope.t()) :: [map()]
  def entries(:cost_invoices, _month, scope), do: scope |> CostInvoiceTransfers.list() |> Enum.map(&pay_once/1)

  def entries(:payouts, month, scope), do: month |> PayoutTransfers.list(scope) |> with_contracts(scope)

  # Each with the contract the employee's profile shows, or nil: without one its fields and the
  # declarations cannot be edited there. Picked as `load_current_contract` picks it.
  defp with_contracts(entries, scope) do
    contracts =
      Payroll.list_employment_contracts!(%{},
        query: [
          filter: [
            member_id: [in: Enum.map(entries, & &1.member_id)],
            status: [in: [:pending_signature, :signed, :active]],
            starts_at: [less_than_or_equal: Date.utc_today()]
          ],
          sort: [starts_at: :desc]
        ],
        scope: scope
      )

    Enum.map(entries, fn entry ->
      Map.put(entry, :contract, Enum.find(contracts, &(&1.member_id == entry.member_id)))
    end)
  end

  # Of an invoice Firmowid has twice only the best copy may be paid. This comes before the other
  # reasons, some of which tell to pay it in another way.
  defp pay_once(%{repeated: :copy} = entry), do: put_in(entry.transfer.skip_reason, :repeated)

  defp pay_once(%{repeated: :settled} = entry), do: put_in(entry.transfer.skip_reason, :other_copy_paid)

  defp pay_once(entry), do: entry

  @doc "The company's Polish accounts in PLN, the default one first."
  @spec paying_accounts(Scope.t()) :: [BankAccount.t()]
  def paying_accounts(scope) do
    [scope: scope]
    |> Finances.list_bank_accounts!()
    |> Enum.filter(&(&1.currency == "PLN" and BatchTransfer.polish_account?(&1.iban)))
    |> Enum.sort_by(&{not &1.is_default, &1.name || &1.institution_name || ""})
  end

  @doc "The file with the transfers of the entries, in their order."
  @spec file([map()], BankAccount.t(), map(), Date.t()) :: binary()
  def file(entries, account, organization, date) do
    entries
    |> Enum.map(& &1.transfer)
    |> ElixirFile.encode(
      %{name: organization.name, address: organization.address, account: account.iban},
      date
    )
  end

  @doc """
  The name of a file downloaded now. Alior Bank refuses a second file whose name begins with the
  same 35 characters.
  """
  @spec filename(kind(), Date.t()) :: String.t()
  def filename(kind, month) do
    now = Calendar.strftime(DateTime.utc_now(), "%y%m%d%H%M%S")

    case kind do
      :cost_invoices -> "faktury-#{now}.pli"
      :payouts -> "wyplaty-#{Calendar.strftime(month, "%Y-%m")}-#{now}.pli"
    end
  end

  @doc "The day the transfers are made: the one asked for, never a past one."
  @spec transfer_date(String.t() | nil, Date.t()) :: Date.t()
  def transfer_date(value, today) do
    case Date.from_iso8601(value || "") do
      {:ok, date} -> Enum.max([date, today], Date)
      {:error, _reason} -> today
    end
  end
end
