defmodule Firmowid.Invoicing.Matching.CertaintyTest do
  use ExUnit.Case, async: true

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.Certainty

  test "the same number alone does not make a payment to another seller certain" do
    invoice = %CostInvoice{
      seller: "Acme Sp. z o.o.",
      seller_display_name: "Acme",
      account_number: "PL61109010140000071219812874",
      due_date: ~D[2026-12-15],
      effective_amount: Money.new!("PLN", "-1230.00"),
      invoice_identifier: "FV 12/12/2026"
    }

    payment = %Transaction{
      creditor_name: "Budmax Hurt S.A.",
      creditor_account: "PL27114020040000300201355387",
      booking_date: ~D[2026-12-15],
      amount: Money.new!("PLN", "-1131.60"),
      remittance_information_unstructured: "FV 12/12/2026"
    }

    refute Certainty.certain?(invoice, payment, 1.0)
    # Any other thing that agrees tells the seller or the invoice apart.
    assert Certainty.certain?(invoice, %{payment | amount: invoice.effective_amount}, 1.0)
    assert Certainty.certain?(invoice, %{payment | creditor_name: "ACME SP. Z O.O."}, 1.0)

    assert Certainty.certain?(
             invoice,
             %{payment | creditor_account: "61109010140000071219812874"},
             1.0
           )
  end

  test "a likely pair is linked only when nothing else fits its invoice or its payment" do
    now = DateTime.utc_now()
    invoice = subscription("first", now)
    payment = subscription_payment("first", ~D[2026-12-03])

    assert Certainty.links([{invoice, payment, 0.97}]) == [{invoice, payment, 0.97}]

    for other <- [
          {invoice, subscription_payment("second", ~D[2026-12-04]), 0.85},
          {subscription("second", now), payment, 0.85}
        ],
        do: assert(Certainty.links([{invoice, payment, 0.97}, other]) == [])

    # The second payment is taken by a certain pair, so it is not a choice for the first invoice.
    second = {subscription("second", now), subscription_payment("second", ~D[2026-12-04]), 0.9999}
    {_invoice, second_payment, _score} = second

    assert Certainty.links([{invoice, payment, 0.97}, {invoice, second_payment, 0.96}, second]) ==
             [second, {invoice, payment, 0.97}]

    # A refund, last month's payment, and an invoice whose twin may still be on its way.
    assert Certainty.links([
             {%{invoice | effective_amount: Money.new!("PLN", "49.00")}, payment, 0.97}
           ]) == []

    assert Certainty.links([{invoice, %{payment | booking_date: ~D[2026-11-22]}, 0.97}]) == []
    assert Certainty.links([{%{invoice | inserted_at: now}, payment, 0.97}]) == []
  end

  defp subscription(id, now) do
    %CostInvoice{
      id: id,
      seller: "Acme Sp. z o.o.",
      seller_display_name: "Acme",
      invoice_identifier: "ABC-#{id}",
      issue_date: ~D[2026-12-01],
      due_date: ~D[2026-12-01],
      inserted_at: DateTime.shift(now, hour: -2),
      effective_amount: Money.new!("PLN", "-49.00")
    }
  end

  defp subscription_payment(id, booking_date) do
    %Transaction{
      id: id,
      creditor_name: "ACME SUBSCRIPTION",
      booking_date: booking_date,
      amount: Money.new!("PLN", "-49.00")
    }
  end
end
