defmodule Firmowid.Invoicing.Changes.ReleaseOverpaidAmount do
  @moduledoc """
  Takes off the links of a sales invoice what they pay above its amount due, which a correction
  lowered, so that the transfers have that money for another invoice or a refund.

  The payments booked last give it back first. No part grows and no link is removed: a transfer whose
  part falls to zero stays linked until a person unlinks it. Where parts cannot be compared with the
  amount due, they stay as they are: a link settles the whole invoice, or the correction changed its
  currency.

  Run it through `Invoicing.release_sales_invoice_overpaid_amount/2`, which locks the rows, loads what
  `lowered_parts/1` needs and leaves out an invoice with nothing to take off, so that the event log
  records only real changes.
  """

  use Ash.Resource.Change

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.Scope

  @impl true
  def change(changeset, _opts, context) do
    scope = Scope.new!(context.actor, context.tenant)

    Ash.Changeset.before_action(changeset, fn changeset ->
      for {link, part} <- lowered_parts(changeset.data),
          do: SalesInvoiceTransaction.set_amount!(link, %{amount: part}, scope: scope)

      changeset
    end)
  end

  @doc """
  The links that pay too much, each with the part it keeps. The invoice needs `:effective_amount_due`,
  `:transactions` and `:transactions_join_assoc`.
  """
  @spec lowered_parts(SalesInvoice.t()) :: [{SalesInvoiceTransaction.t(), Money.t()}]
  def lowered_parts(%{transactions_join_assoc: links, effective_amount_due: %Money{currency: currency} = due} = invoice) do
    if Enum.all?(links, &match?(%Money{currency: ^currency}, &1.amount)) do
      paid = Enum.reduce(links, Money.zero(due), &Money.add!(&1.amount, &2))
      booked = Map.new(invoice.transactions, &{&1.id, Date.to_gregorian_days(&1.booking_date)})

      {parts, _excess} =
        links
        |> Enum.sort_by(&{booked[&1.transaction_id], &1.transaction_id}, :desc)
        |> Enum.map_reduce(Money.sub!(paid, larger(due, Money.zero(due))), fn link, excess ->
          freed = link.amount |> smaller(excess) |> larger(Money.zero(due))
          {{link, Money.sub!(link.amount, freed)}, Money.sub!(excess, freed)}
        end)

      Enum.reject(parts, fn {link, part} -> Money.equal?(link.amount, part) end)
    else
      []
    end
  end

  defp smaller(first, second), do: if(Money.compare!(first, second) == :gt, do: second, else: first)

  defp larger(first, second), do: if(Money.compare!(first, second) == :lt, do: second, else: first)
end
