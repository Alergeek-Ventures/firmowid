defmodule Firmowid.Invoicing.Matching.CardPaymentsTest do
  use ExUnit.Case, async: true

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.CardPayments

  test "pairs a card invoice with the only payment of its amount" do
    invoice = invoice("card")
    payment = payment("payment")

    assert CardPayments.pairs([invoice], [payment, payment("other", amount: "-99.00")]) == [{invoice, payment}]
  end

  test "leaves the pair alone when it would be a guess" do
    invoice = invoice("card")
    payment = payment("payment")

    # A transfer of that amount or another invoice of it could be the other side as well.
    assert CardPayments.pairs([invoice], [payment, payment("later", booked: ~D[2026-03-20])]) == []
    assert CardPayments.pairs([invoice, invoice("transfer", method: :bank_transfer)], [payment]) == []

    assert CardPayments.pairs([invoice], [payment("late", booked: ~D[2026-03-09])]) == []
    assert CardPayments.pairs([invoice], [payment("refund", amount: "187.43")]) == []
    assert CardPayments.pairs([invoice], [payment("euro", currency: "EUR")]) == []
    assert CardPayments.pairs([invoice("transfer", method: :bank_transfer)], [payment]) == []
  end

  defp invoice(id, options \\ []) do
    %CostInvoice{
      id: id,
      invoice_identifier: "PP/118",
      issue_date: ~D[2026-03-05],
      due_date: ~D[2026-03-05],
      effective_amount: Money.new!("PLN", "-187.43"),
      effective_payment_method: Keyword.get(options, :method, :card)
    }
  end

  defp payment(id, options \\ []) do
    %Transaction{
      id: id,
      amount: Money.new!(Keyword.get(options, :currency, "PLN"), Keyword.get(options, :amount, "-187.43")),
      booking_date: Keyword.get(options, :booked, ~D[2026-03-06]),
      remittance_information_unstructured: "Płatność kartą"
    }
  end
end
