defmodule Firmowid.Invoicing.SellerAccount do
  @moduledoc """
  Compares the bank account a cost invoice asks to pay with the accounts on the seller's
  earlier invoices: a changed account is worth confirming with the seller before paying.
  """

  import Ash.Expr, only: [expr: 1]

  alias Firmowid.Core.Nip
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Scope

  require Ash.Query

  # A company without a bank connection never settles an invoice here, so without an end every
  # later invoice of the seller would be announced.
  @unsettled_days 60

  @typedoc """
  A changed account: the one before it with its invoice's date and, when an earlier invoice
  already gave the new one and still waits for its payment, that invoice's date.
  """
  @type change :: %{
          account: String.t(),
          previous_account: String.t(),
          previous_on: Date.t(),
          unpaid_since: Date.t() | nil
        }

  @doc """
  Returns the changed account of each invoice that has one, by the invoice's id.

  An account is changed when none of the seller's earlier invoices gives it. It still counts as
  changed on the seller's next invoices of the following #{@unsettled_days} days, as long as none
  of the earlier ones with it is settled: a fake sent twice must not vouch for itself.

  Only a valid NIP identifies the seller, so an invoice without one, without an account or
  without an issue date has no change, and neither does the seller's first invoice with an
  account, unless a correction gives it another one. Needs `effective_seller_nip` and
  `effective_account_number` loaded, and reads the history of all the sellers in one query.
  """
  @spec changes([CostInvoice.t()], Scope.t()) :: %{Ash.UUID.t() => change()}
  def changes(invoices, scope) do
    compared =
      for invoice <- invoices,
          account = AccountNumber.key(invoice.effective_account_number),
          invoice.issue_date != nil and Nip.valid?(invoice.effective_seller_nip),
          do: {invoice, Nip.normalize_digits(invoice.effective_seller_nip), account}

    history = history(compared, scope)

    for {invoice, nip, account} <- compared,
        earlier =
          Enum.filter(history[nip] || [], &Date.before?(&1.issue_date, invoice.issue_date)),
        change = change(invoice, account, earlier) || corrected_account(invoice, account, earlier),
        into: %{},
        do: {invoice.id, change}
  end

  defp change(invoice, account, earlier) do
    case Enum.filter(earlier, &(AccountNumber.key(&1.account_number) == account)) do
      [] ->
        earlier |> List.first() |> change_from(account, nil)

      same ->
        first = List.last(same)

        if Date.diff(invoice.issue_date, first.issue_date) <= @unsettled_days and
             not Enum.any?(same, & &1.calculations.settled?) do
          earlier
          |> Enum.find(&Date.before?(&1.issue_date, first.issue_date))
          |> change_from(account, first.issue_date)
        end
    end
  end

  # A correction may give another account than the invoice it corrects. With no earlier invoice of the
  # seller, that invoice is the only one to compare with.
  defp corrected_account(invoice, account, []) do
    if AccountNumber.key(invoice.account_number) not in [nil, account],
      do: change_from(invoice, account, nil)
  end

  defp corrected_account(_invoice, _account, _earlier), do: nil

  defp change_from(nil, _account, _unpaid_since), do: nil

  defp change_from(previous, account, unpaid_since) do
    %{
      account: account,
      previous_account: AccountNumber.key(previous.account_number),
      previous_on: previous.issue_date,
      unpaid_since: unpaid_since
    }
  end

  defp history([], _scope), do: %{}

  # The list action sorts by issue date, newest first; the id settles invoices of one day.
  # Corrections are rows of their own, settled with the invoice they correct.
  defp history(compared, scope) do
    nips =
      for {_invoice, nip, _account} <- compared,
          spelling <- [nip, "PL" <> nip],
          uniq: true,
          do: spelling

    last_day =
      compared
      |> Enum.map(fn {invoice, _nip, _account} -> invoice.issue_date end)
      |> Enum.max(Date)

    %{}
    |> CostInvoice.query_to_list(scope: scope)
    |> Ash.Query.filter(
      issue_date < ^last_day and not is_nil(account_number) and
        fragment("regexp_replace(upper(coalesce(?, '')), '[^0-9A-Z]', '', 'g')", seller_nip) in ^nips
    )
    |> Ash.Query.sort(id: :desc)
    |> Ash.Query.select([:issue_date, :account_number, :seller_nip])
    |> Ash.Query.calculate(
      :settled?,
      :boolean,
      expr(
        skip_invoicing or exists(transactions, true) or
          exists(original_invoice, skip_invoicing or exists(transactions, true))
      )
    )
    |> then(&CostInvoice.list!(query: &1, scope: scope))
    |> Enum.filter(&AccountNumber.key(&1.account_number))
    |> Enum.group_by(&Nip.normalize_digits(&1.seller_nip))
  end
end
