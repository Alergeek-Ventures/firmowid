defmodule Firmowid.Invoicing.Changes.ValidateTransactionAvailability do
  @moduledoc """
  Checks transaction eligibility and keeps cost invoice payments on the original.

  No transaction can be linked to an overpaid cost invoice while the seller owes its refund. The
  analysis and the income tax forecast leave such an invoice out, because it does not state its cost
  (FIR-698), and a linked transaction counts only through its invoice, so money that paid for the
  purchase in advance would be in no figure. A skipped transaction counts on its own,
  in the forecast once it has a cost category.
  """

  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Finances
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Scope

  # A company API key's account may run it too, which `Scope.new!/2` does not take.
  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      ids = Ash.Changeset.get_argument(changeset, :transaction_ids)
      scope = %Scope{actor: context.actor, tenant: context.tenant}

      available_ids =
        %{ids: ids}
        |> Finances.list_transactions!(
          query: [lock: :for_update, sort: [id: :asc]],
          load: [:invoice_matchable?],
          scope: scope
        )
        |> Enum.filter(& &1.invoice_matchable?)
        |> MapSet.new(& &1.id)

      cond do
        awaits_overpayment_refund?(changeset.data, scope) ->
          Ash.Changeset.add_error(changeset,
            field: :transaction_ids,
            message: gettext_noop("The seller owes you a refund on this invoice, so no transfer can be linked to it.")
          )

        original_invoice?(changeset.data, scope) and
            Enum.all?(ids, &MapSet.member?(available_ids, &1)) ->
          changeset

        true ->
          Ash.Changeset.add_error(changeset,
            field: :transaction_ids,
            message: gettext_noop("Could not link this transaction to the invoice.")
          )
      end
    end)
  end

  defp awaits_overpayment_refund?(%CostInvoice{} = invoice, scope) do
    invoice
    |> Ash.load!([:amount, :invoice_type, :effective_amount], scope: scope)
    |> CostInvoice.awaits_overpayment_refund?()
  end

  defp awaits_overpayment_refund?(_invoice, _scope), do: false

  defp original_invoice?(%CostInvoice{} = invoice, scope) do
    invoice = Ash.load!(invoice, :original_invoice, scope: scope)
    is_nil(invoice.original_invoice)
  end

  defp original_invoice?(_invoice, _scope), do: true
end
