defmodule Firmowid.Invoicing.Matching.CardPayments do
  @moduledoc """
  Pairs a cost invoice paid by card or phone with its payment by the amount alone.

  The bank often names no payee of such a payment, or a terminal instead of the seller, so the model
  scores the pair low however well the rest agrees. An equal amount within days of the purchase is
  telling as long as nothing else has it, which is enough to ask a person, not to link.
  """

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.Certainty
  alias Firmowid.Invoicing.Matching.Windowing

  # A bank books a card payment within a few days.
  @booking_days 3

  @doc """
  The pairs among the pending cost invoices, with `effective_amount` and `effective_payment_method`
  loaded, and the pending transactions.
  """
  @spec pairs([CostInvoice.t()], [Transaction.t()]) :: [{CostInvoice.t(), Transaction.t()}]
  def pairs(cost_invoices, transactions) do
    invoices = Enum.group_by(cost_invoices, &amount(&1.effective_amount))

    payments =
      transactions |> Enum.filter(&Money.negative?(&1.amount)) |> Enum.group_by(&amount(&1.amount))

    for invoice <- cost_invoices,
        invoice.effective_payment_method in [:card, :mobile],
        same_amount = amount(invoice.effective_amount),
        [payment] <- [payments |> Map.get(same_amount, []) |> Enum.filter(&could_pay?(&1, invoice))],
        abs(Date.diff(payment.booking_date, invoice.due_date)) <= @booking_days,
        [_only_invoice] <- [Enum.filter(invoices[same_amount], &could_pay?(payment, &1))],
        not Certainty.contradicted?(invoice, payment),
        do: {invoice, payment}
  end

  # Whatever could be the other side at all makes the pair a guess, also outside the few days.
  defp could_pay?(payment, invoice) do
    case Windowing.date_window(invoice) do
      nil -> false
      {from, to} -> payment.booking_date in Date.range(from, to, 1)
    end
  end

  defp amount(amount), do: {Money.to_currency_code(amount), amount |> Money.to_decimal() |> Decimal.abs() |> Decimal.normalize()}
end
