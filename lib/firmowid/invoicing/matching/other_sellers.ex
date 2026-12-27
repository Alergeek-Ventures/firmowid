defmodule Firmowid.Invoicing.Matching.OtherSellers do
  @moduledoc """
  Tells the transfers that went to the account of another seller than the invoice's.

  Two sellers may give their invoices the same number for the same amount, and similar names do not
  tell them apart, so such a pair scores as high as a right one. The account does: when an invoice
  of another seller gives it and none of this one's does, the pair is never linked automatically,
  only proposed. An account no invoice gives says nothing, since many sellers are paid to one that
  is not on the invoice.

  Only a valid NIP identifies a seller, as in `Firmowid.Invoicing.SellerAccount`.
  """

  alias Firmowid.Core.Nip
  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Scope

  require Ash.Query

  @typedoc "The sellers whose invoices give an account, by its key, and whether it is a factor's there."
  @type t :: %{String.t() => [{nip :: String.t(), factors? :: boolean()}]}

  @doc "Reads the accounts on all cost invoices, when any of the given invoices is one."
  @spec load([CostInvoice.t() | SalesInvoice.t()], Scope.t()) :: t()
  def load(invoices, scope) do
    if Enum.any?(invoices, &is_struct(&1, CostInvoice)), do: read(scope), else: %{}
  end

  defp read(scope) do
    query =
      CostInvoice
      |> Ash.Query.filter(not is_nil(account_number) and not is_nil(seller_nip))
      |> Ash.Query.select([:account_number, :account_is_factors, :seller_nip])

    %{}
    |> Invoicing.list_cost_invoices!(query: query, scope: scope)
    |> Enum.filter(&(nip(&1) && AccountNumber.key(&1.account_number)))
    |> Enum.group_by(
      &AccountNumber.key(&1.account_number),
      &{nip(&1), &1.account_is_factors == true}
    )
  end

  @doc "Whether the transaction paid another seller than the invoice's."
  @spec paid?(t(), CostInvoice.t() | SalesInvoice.t(), Transaction.t()) :: boolean()
  def paid?(accounts, invoice, transaction) do
    nip = nip(invoice)
    sellers = Map.get(accounts, AccountNumber.key(transaction.creditor_account), [])

    # A factor's account is of none of the sellers who sold it their invoices.
    nip != nil and not List.keymember?(sellers, nip, 0) and List.keymember?(sellers, false, 1)
  end

  @doc """
  Whether the transaction may have paid another seller: as `paid?/3`, and also when the invoice
  gives neither a NIP nor that account, so that nothing says the account is its seller's.
  """
  @spec maybe_paid?(t(), CostInvoice.t() | SalesInvoice.t(), Transaction.t()) :: boolean()
  def maybe_paid?(_accounts, %SalesInvoice{}, _transaction), do: false

  def maybe_paid?(accounts, %CostInvoice{} = invoice, transaction) do
    key = AccountNumber.key(transaction.creditor_account)
    sellers = Map.get(accounts, key, [])

    paid?(accounts, invoice, transaction) or
      (nip(invoice) == nil and AccountNumber.key(invoice.account_number) != key and
         List.keymember?(sellers, false, 1))
  end

  defp nip(%CostInvoice{seller_nip: nip}), do: if(Nip.valid?(nip), do: Nip.normalize_digits(nip))
  defp nip(%SalesInvoice{}), do: nil
end
