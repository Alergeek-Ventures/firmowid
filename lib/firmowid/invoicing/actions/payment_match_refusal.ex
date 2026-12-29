defmodule Firmowid.Invoicing.Actions.PaymentMatchRefusal do
  @moduledoc """
  Remembers that a transfer does not pay an invoice, or forgets it.

  The pair is stored as "Not this invoice" in the inbox stores it, so automatic matching and the
  inbox leave it alone (`Firmowid.Invoicing.Matching.Refusals`).

  ## Options

    * `:operation` — `:refuse` or `:allow_again`
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: Firmowid.Gettext

  alias Ash.Error.Action.InvalidArgument
  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Scope

  @doc "What `conflict/2` reads of an invoice of this side."
  @spec loads(:cost | :sales) :: keyword() | [atom()]
  def loads(:cost), do: [:transactions]
  def loads(:sales), do: [:transactions, expected_transactions: :transactions]

  @doc """
  Why the pair cannot be refused now, as a Gettext message, or `nil`. Unlinking an invoice's transfer
  already remembers the pair, so a linked one has to be unlinked instead. Of the transaction only its id
  is read, so a caller that has no record yet may pass the id alone.
  """
  @spec conflict(struct(), struct() | %{id: String.t()}) :: String.t() | nil
  def conflict(invoice, transaction) do
    cond do
      linked?(invoice, transaction) ->
        gettext_noop("The transfer is linked to this invoice. Unlink it first.")

      # An invoice paid on issue is linked to its transfer through the payment it expects.
      Enum.any?(expected(invoice), &linked?(&1, transaction)) ->
        gettext_noop("The transfer pays this invoice's expected payment. Unlink it from there first.")

      true ->
        nil
    end
  end

  defp expected(%SalesInvoice{expected_transactions: expected}), do: expected
  defp expected(_cost), do: []

  defp linked?(%{transactions: transactions}, %{id: id}), do: Enum.any?(transactions, &(&1.id == id))

  @impl true
  def run(input, [operation: operation], context) do
    scope = %Scope{actor: context.actor, tenant: context.tenant}
    %{invoice_id: invoice_id, transaction_id: transaction_id} = input.arguments

    with {:ok, side, invoice} <- get_invoice(invoice_id, scope),
         {:ok, transaction} <- Finances.get_transaction(transaction_id, scope: scope),
         {:ok, result} <- apply_operation(operation, invoice, transaction, scope) do
      {:ok, Map.merge(result, %{side: side, invoice_id: invoice.id, transaction_id: transaction.id})}
    end
  end

  # The caller names only an id: it is a cost, or else a sale.
  defp get_invoice(id, scope) do
    with {:ok, nil} <-
           Invoicing.get_cost_invoice(id,
             not_found_error?: false,
             load: loads(:cost),
             scope: scope
           ),
         {:ok, invoice} <- Invoicing.get_sales_invoice(id, load: loads(:sales), scope: scope) do
      {:ok, :sales, invoice}
    else
      {:ok, invoice} -> {:ok, :cost, invoice}
      {:error, error} -> {:error, error}
    end
  end

  defp apply_operation(:refuse, invoice, transaction, scope) do
    message = conflict(invoice, transaction)

    cond do
      message -> {:error, InvalidArgument.exception(field: :transaction_id, message: message)}
      refused?(invoice, transaction, scope) -> {:ok, %{}}
      true -> store_refusal(inbox_ids(invoice, transaction), scope)
    end
  end

  # A pair put aside only for some days is not refused, so it stays aside.
  defp apply_operation(:allow_again, invoice, transaction, scope) do
    ids = inbox_ids(invoice, transaction)

    for %{until: nil, item_id: id} = snooze <- Core.list_inbox_snoozes!(scope: scope),
        id in ids,
        do: Core.restore_inbox_item!(snooze, scope: scope)

    # The event log still holds a link a person undid.
    {:ok, %{can_be_proposed: not refused?(invoice, transaction, scope)}}
  end

  # Either id hides the pair at every stage of the invoice. The one a person put aside for some days
  # is left alone, so that allowing the pair again brings that back too.
  defp store_refusal(ids, scope) do
    for_days =
      for %{until: %DateTime{}, item_id: id} <- Core.list_inbox_snoozes!(scope: scope), do: id

    with {:ok, _snooze} <-
           ids
           |> Enum.find(hd(ids), &(&1 not in for_days))
           |> Core.snooze_inbox_item(nil, scope: scope),
         do: {:ok, %{}}
  end

  defp refused?(invoice, transaction, scope),
    do: [invoice] |> Refusals.load(scope) |> Refusals.refused?(invoice, transaction)

  # The earlier stage first: once the invoice is overdue, a day it was put aside until no longer counts.
  defp inbox_ids(invoice, transaction),
    do: [Refusals.inbox_id(invoice, transaction), Refusals.overdue_inbox_id(invoice, transaction)]
end
