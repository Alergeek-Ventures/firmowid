defmodule Firmowid.Invoicing.InvoiceTransfers do
  @moduledoc "The transfers that pay a company's cost invoices, for its payment file."

  alias Firmowid.Finances.PaymentFile
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SellerAccount
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  require Ash.Query

  # A company without a bank connection never settles an invoice here, so without an end every
  # invoice it ever paid would be listed.
  @months 6

  # From this gross amount an invoice for goods and services of annex 15 must be paid with split
  # payment (art. 108a of the VAT Act), whether or not Firmowid has read it from the document.
  @split_payment_amount Decimal.new(15_000)

  @typedoc "A transfer with its invoice, and the change of the seller's account to warn about."
  @type t :: %{
          id: Ash.UUID.t(),
          transfer: PaymentFile.transfer(),
          skip_reason: PaymentFile.skip_reason() | :split_payment | :maybe_split_payment | nil,
          due_on: Date.t() | nil,
          account_change: SellerAccount.change() | nil,
          read_from_document?: boolean()
        }

  @doc """
  Returns the transfers of the unpaid cost invoices issued or due in the last #{@months} months, or
  due later, those due first at the top. Leaves out what another payment method settles, such as a
  card.
  """
  @spec list(Scope.t()) :: [t()]
  def list(scope) do
    invoices = unpaid(scope)
    account_changes = SellerAccount.changes(invoices, scope)

    invoices
    |> Enum.sort_by(& &1.id)
    |> Enum.sort_by(&(&1.effective_due_date || ~D[9999-12-31]), Date)
    |> Enum.map(fn invoice ->
      transfer = invoice |> CostInvoice.transfer_details() |> PaymentFile.transfer()

      %{
        id: invoice.id,
        transfer: transfer,
        skip_reason: transfer.skip_reason || split_payment(invoice, transfer),
        due_on: invoice.effective_due_date,
        account_change: account_changes[invoice.id],
        read_from_document?: invoice.invoice_source == "document"
      }
    end)
  end

  defp unpaid(scope) do
    since = Date.shift(LocalDate.today(), month: -@months)

    query =
      CostInvoice
      |> Ash.Query.filter(
        (issue_date >= ^since or effective_due_date >= ^since) and
          effective_amount[:amount] < 0 and not awaiting_history_reconciliation and
          (is_nil(effective_payment_method) or effective_payment_method == :bank_transfer) and
          not exists(correction_invoices, exists(transactions, true))
      )
      |> Ash.Query.load([
        :invoice_source,
        :effective_amount,
        :effective_due_date,
        :effective_seller,
        :effective_seller_address,
        :effective_seller_nip,
        :effective_account_number,
        :correction_invoices
      ])

    Invoicing.list_cost_invoices!(
      %{reconciliation: :pending, merge_corrections: true},
      query: query,
      scope: scope
    )
  end

  defp split_payment(invoice, transfer) do
    cond do
      Enum.any?([invoice | invoice.correction_invoices], & &1.split_payment) ->
        :split_payment

      invoice.split_payment == false ->
        nil

      Decimal.gt?(Money.to_decimal(transfer.amount), @split_payment_amount) ->
        :maybe_split_payment

      true ->
        nil
    end
  end
end
