defmodule Firmowid.Invoicing.Changes.ValidateTransactionAvailability do
  @moduledoc """
  Refuses to link transactions to a document no payment can belong to, and transactions that are
  settled otherwise. A difference in amount, currency or direction is no reason to refuse:
  installments, refunds and payments in another currency are all legitimate. Neither is a cancelled
  invoice: its payment and its refund may both be linked only after the correction.

  No transaction can be linked to an overpaid cost invoice while the seller owes its refund. The
  analysis and the income tax forecast leave such an invoice out, because it does not state its cost
  (FIR-698), and a linked transaction counts only through its invoice, so money that paid for the
  purchase in advance would be in no figure. A skipped transaction counts on its own,
  in the forecast once it has a cost category.
  """

  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Scope

  # A company API key's account may run it too, which `Scope.new!/2` does not take.
  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      ids = Ash.Changeset.get_argument(changeset, :transaction_ids)
      scope = %Scope{actor: context.actor, tenant: context.tenant}

      case refusal(changeset, ids, scope) do
        nil -> changeset
        message -> Ash.Changeset.add_error(changeset, field: :transaction_ids, message: message)
      end
    end)
  end

  defp refusal(changeset, ids, scope) do
    transactions =
      Finances.list_transactions!(%{ids: ids},
        query: [lock: :for_update, sort: [id: :asc]],
        load: [:invoice_matchable?, :direction],
        scope: scope
      )

    known_payment? = Ash.Changeset.get_argument(changeset, :known_payment?) == true

    if(!known_payment?,
      do: changeset.data |> load_invoice(scope) |> invoice_refusal(transactions)
    ) ||
      transactions_refusal(ids, transactions)
  end

  defp load_invoice(%CostInvoice{} = invoice, scope) do
    Ash.load!(invoice, [:amount, :invoice_type, :effective_amount, :original_invoice], scope: scope)
  end

  defp load_invoice(%SalesInvoice{} = invoice, scope) do
    Ash.load!(
      invoice,
      [
        :ksef_invoice_kind,
        :corrected_invoice_id,
        :given_correction_shares,
        transactions: [:direction],
        expected_transactions: [:is_fulfilled]
      ],
      scope: scope
    )
  end

  @doc """
  Why the invoice cannot take the transactions, as a Gettext message id, or `nil` when it can.

  An invoice paid on issue is refused only a transfer that is the payment it still expects, of exactly
  that amount: it belongs to the expectation, which would otherwise wait for ever. Any other is taken,
  such as what a correction added, a part or one transfer for several invoices. So is one of that amount
  when the invoice has another of the same amount: this action refuses such a link, so the money came past
  the expectation, as the wizard links the transfer that paid the pro forma.

  Transactions a sales invoice has already are linked again only to work out their parts
  (`AssignTransferAmounts`), so then the invoice is not refused.

  A cost needs `:amount`, `:invoice_type`, `:effective_amount` and `:original_invoice`; a sale
  `:given_correction_shares`, `:transactions` with `:direction` and `:expected_transactions` with
  `:is_fulfilled`; the transactions `:direction`.
  """
  @spec invoice_refusal(CostInvoice.t() | SalesInvoice.t(), [Transaction.t()]) :: String.t() | nil
  def invoice_refusal(%CostInvoice{} = invoice, _transactions) do
    cond do
      CostInvoice.awaits_overpayment_refund?(invoice) ->
        gettext_noop("The seller owes you a refund on this invoice, so no transfer can be linked to it.")

      invoice.original_invoice ->
        correction_refusal()

      true ->
        nil
    end
  end

  def invoice_refusal(%SalesInvoice{} = invoice, transactions) do
    linked_ids = Enum.map(invoice.transactions, & &1.id)

    cond do
      Enum.all?(transactions, &(&1.id in linked_ids)) ->
        nil

      SalesInvoice.correction?(invoice) and not SalesInvoice.standalone_correction?(invoice) ->
        correction_refusal()

      Enum.any?(transactions, &expected_payment?(&1, invoice)) ->
        gettext_noop("The invoice was paid when issued. Link the transfer to its expected payment instead.")

      true ->
        nil
    end
  end

  defp expected_payment?(%{direction: :income} = transaction, invoice) do
    Enum.any?(invoice.expected_transactions, &(not &1.is_fulfilled and brings?(transaction, &1))) and
      not Enum.any?(
        invoice.transactions,
        &(&1.direction == :income and same_amount?(&1, transaction))
      )
  end

  defp expected_payment?(_transaction, _invoice), do: false

  defp brings?(transaction, expected), do: Money.equal?(Money.abs(transaction.amount), expected.amount)

  defp same_amount?(one, other), do: Money.equal?(Money.abs(one.amount), Money.abs(other.amount))

  defp correction_refusal,
    do: gettext_noop("A correction is settled with the invoice it corrects. Choose that invoice instead.")

  @doc """
  Why the transactions with these ids cannot be linked to any invoice, as a Gettext message id, or
  `nil` when they can. `transactions` are the ones found, with `:invoice_matchable?` loaded.
  """
  @spec transactions_refusal([Ash.UUID.t()], [Transaction.t()]) :: String.t() | nil
  def transactions_refusal(ids, transactions) do
    available_ids = for %{invoice_matchable?: true, id: id} <- transactions, do: id

    if Enum.any?(ids, &(&1 not in available_ids)),
      do: gettext_noop("Could not link this transaction to the invoice.")
  end
end
