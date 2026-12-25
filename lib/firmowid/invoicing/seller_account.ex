defmodule Firmowid.Invoicing.SellerAccount do
  @moduledoc """
  Compares the bank account a cost invoice asks to pay with the accounts on the seller's
  earlier invoices: a changed account is worth confirming with the seller before paying.
  """

  alias Firmowid.Core.Nip
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Scope

  require Ash.Query

  @doc """
  Returns the seller's latest earlier invoice with an account when none of the earlier ones
  gives the account of this invoice, and `nil` otherwise.

  Only a valid NIP identifies the seller, so an invoice without one, without an account or
  without an issue date gives `nil`, and so does the seller's first invoice with an account.
  Needs `effective_seller_nip` and `effective_account_number` loaded.
  """
  @spec previous_invoice_if_new(CostInvoice.t(), Scope.t()) :: CostInvoice.t() | nil
  def previous_invoice_if_new(%CostInvoice{} = invoice, scope) do
    account = AccountNumber.key(invoice.effective_account_number)

    if account && invoice.issue_date && Nip.valid?(invoice.effective_seller_nip) do
      earlier = earlier_invoices_with_account(invoice, scope)

      if Enum.all?(earlier, &(AccountNumber.key(&1.account_number) != account)),
        do: List.first(earlier)
    end
  end

  # The list action sorts by issue date, newest first; the id settles invoices of one day.
  # Corrections are rows of their own.
  defp earlier_invoices_with_account(invoice, scope) do
    nip = Nip.normalize_digits(invoice.effective_seller_nip)

    %{}
    |> CostInvoice.query_to_list(scope: scope)
    |> Ash.Query.filter(
      issue_date < ^invoice.issue_date and not is_nil(account_number) and
        fragment("regexp_replace(upper(coalesce(?, '')), '[^0-9A-Z]', '', 'g')", seller_nip) in ^[
          nip,
          "PL" <> nip
        ]
    )
    |> Ash.Query.sort(id: :desc)
    |> Ash.Query.select([:issue_date, :account_number])
    |> then(&CostInvoice.list!(query: &1, scope: scope))
    |> Enum.filter(&AccountNumber.key(&1.account_number))
  end
end
