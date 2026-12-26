defmodule Firmowid.Invoicing.CostInvoiceTransfers do
  @moduledoc """
  The transfers that pay the open cost invoices, for whoever asks what to pay.

  Corrections count in the invoice they correct, as everywhere an invoice is paid
  (`CostInvoice.effective_*`). Listing settles nothing: an invoice is paid once its bank transaction
  is matched.
  """

  alias Firmowid.Finances.BatchTransfer
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.RepeatedInvoice
  alias Firmowid.Invoicing.SellerAccount
  alias Firmowid.Scope

  require Ash.Query

  @type entry :: %{
          transfer: BatchTransfer.t(),
          swift: String.t() | nil,
          due_on: Date.t(),
          account_change: SellerAccount.change() | nil,
          read_from_document?: boolean(),
          unverified?: boolean(),
          partly_paid?: boolean(),
          account_is_factors?: boolean(),
          repeated: RepeatedInvoice.role() | nil
        }

  @doc """
  Lists the open invoices to be paid by transfer, the latest due first. An invoice without a payment
  method counts as one, and an invoice without a due date is due on its issue date. An
  `unverified?` one was read from a document, or does not say whether it requires split payment.

  What the seller says was paid before the invoice was issued is taken off the amount, and an invoice
  paid in full that way is left out. One Firmowid has twice is listed twice, each with its role in
  `repeated`.
  """
  @spec list(Scope.t()) :: [entry()]
  def list(scope) do
    invoices =
      %{reconciliation: :pending, merge_corrections: true}
      |> CostInvoice.query_to_list(scope: scope)
      |> Ash.Query.filter(
        awaiting_history_reconciliation == false and effective_amount[:amount] < 0 and
          (is_nil(effective_payment_method) or effective_payment_method == :bank_transfer) and
          not exists(correction_invoices, exists(transactions, true))
      )
      |> then(
        &CostInvoice.list!(
          query: &1,
          scope: scope,
          load: [
            :effective_amount,
            :effective_due_date,
            :effective_seller,
            :effective_seller_nip,
            :effective_account_number,
            :effective_account_swift,
            :effective_account_is_factors,
            :invoice_source,
            correction_invoices: [:split_payment, :paid_before_issue, :amount]
          ]
        )
      )
      |> Enum.filter(&Money.positive?(left_to_pay(&1)))

    changes = SellerAccount.changes(invoices, scope)
    repeated = RepeatedInvoice.roles(invoices, scope)

    invoices
    |> Enum.map(fn invoice ->
      %{
        transfer: transfer(invoice),
        swift: invoice.effective_account_swift,
        due_on: invoice.effective_due_date || invoice.issue_date,
        account_change: changes[invoice.id],
        read_from_document?: invoice.invoice_source == "document",
        unverified?: invoice.invoice_source == "document" or split_payment_unknown?(invoice),
        partly_paid?: not Decimal.eq?(paid_before_issue(invoice), 0),
        account_is_factors?: invoice.effective_account_is_factors == true,
        repeated: repeated[invoice.id]
      }
    end)
    |> Enum.sort_by(&{Date.to_gregorian_days(&1.due_on), &1.transfer.id}, :desc)
  end

  defp transfer(invoice) do
    BatchTransfer.new(%{
      id: invoice.id,
      recipient: invoice.effective_seller,
      account: invoice.effective_account_number,
      amount: left_to_pay(invoice),
      title: CostInvoice.transfer_title(invoice),
      skip_reason: if(split_payment?(invoice), do: :split_payment)
    })
  end

  defp left_to_pay(invoice) do
    paid = Money.new!(invoice.effective_amount.currency, paid_before_issue(invoice))
    invoice.effective_amount |> Money.abs() |> Money.sub!(paid)
  end

  # As in `effective_amount`, a correction counts when it is in the invoice's currency. A refund a
  # correction calls paid never makes the rest higher than the invoice.
  defp paid_before_issue(invoice) do
    [invoice | invoice.correction_invoices]
    |> Enum.filter(&(&1.paid_before_issue && &1.amount.currency == invoice.amount.currency))
    |> Enum.reduce(Decimal.new(0), &Decimal.add(&1.paid_before_issue, &2))
    |> Decimal.max(0)
  end

  defp split_payment_unknown?(invoice), do: Enum.any?([invoice | invoice.correction_invoices], &is_nil(&1.split_payment))

  # A correction may be silent about it or wrong, so one mark is enough to leave the invoice out.
  defp split_payment?(invoice), do: Enum.any?([invoice | invoice.correction_invoices], &(&1.split_payment == true))
end
