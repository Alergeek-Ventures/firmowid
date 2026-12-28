defmodule Firmowid.Invoicing.Matching.RefundTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.Refund
  alias Firmowid.Invoicing.Matching.Windowing

  test "what the seller still owes back" do
    correction = %{invoice_type: :kor, amount: pln("200.00"), effective_amount: pln("200.00")}
    corrected = %{effective_amount: pln("-800.00"), correction_invoices: [correction("200.00")]}

    cases = [
      {"a correction without its original", correction, "200.00"},
      {"the same, skipped", Map.put(correction, :skip_invoicing, true), nil},
      {"the same with its original, which it belongs to", Map.put(correction, :has_original_invoice, true), nil},
      {"an unpaid invoice", %{}, nil},
      {"a paid invoice", %{transactions: [transfer("-1000.00")]}, nil},
      {"paid 10 too much, without a correction", %{transactions: [transfer("-1010.00")]}, nil},
      {"corrected after it was paid", Map.put(corrected, :transactions, [transfer("-1000.00")]), "200.00"},
      {"the same, skipped later", Map.merge(corrected, %{transactions: [transfer("-1000.00")], skip_invoicing: true}),
       nil},
      {"corrected before it was paid", Map.put(corrected, :transactions, [transfer("-800.00")]), nil},
      {"corrected and unpaid", corrected, nil},
      {"refunded", Map.put(corrected, :transactions, [transfer("-1000.00"), transfer("200.00")]), nil},
      {"refunded in part", Map.put(corrected, :transactions, [transfer("-1000.00"), transfer("120.00")]), "80.00"},
      {"paid together with another invoice",
       Map.put(corrected, :transactions, [
         %{transfer("-1000.00") | cost_invoices_join_assoc: [%{}, %{}]}
       ]), nil},
      {"its correction holds the refund already",
       Map.put(
         %{
           corrected
           | correction_invoices: [%{correction("200.00") | reconciliation_status: :matched}]
         },
         :transactions,
         [transfer("-1000.00")]
       ), nil},
      {"overpaid earlier, which no transfer settles", %{amount: pln("200.00"), effective_amount: pln("200.00")}, nil}
    ]

    for {name, attrs, owed} <- cases,
        do: assert({name, Refund.owed(invoice(attrs))} == {name, owed && pln(owed)})
  end

  test "what is still to pay when only the refund is linked" do
    corrected = %{effective_amount: pln("-800.00"), correction_invoices: [correction("200.00")]}
    refund = transfer("200.00")

    cases = [
      {"its payment was unlinked", Map.put(corrected, :transactions, [refund]), "-1000.00"},
      {"paid and refunded", Map.put(corrected, :transactions, [transfer("-1000.00"), refund]), nil},
      {"no transfer", corrected, nil},
      # A credit note read from a file as an ordinary cost, which no payment belongs to.
      {"never corrected", %{transactions: [refund]}, nil}
    ]

    for {name, attrs, missing} <- cases,
        do: assert({name, Refund.missing_payment(invoice(attrs))} == {name, missing && pln(missing)})
  end

  test "an invoice paid in another currency is refunded in full by any transfer back" do
    corrected = %{
      amount: eur("-1000.00"),
      effective_amount: eur("-800.00"),
      correction_invoices: [
        %{correction("200.00") | amount: eur("200.00"), issue_date: ~D[2026-02-20]}
      ],
      transactions: [transfer("-4300.00")]
    }

    assert Refund.owed(invoice(corrected)) == eur("200.00")
    partly = Map.update!(corrected, :transactions, &[transfer("100.00") | &1])
    assert Refund.owed(invoice(partly)) == nil
  end

  test "nothing is owed when the correction came before the payment in another currency" do
    corrected = %{
      amount: eur("-1000.00"),
      effective_amount: eur("-800.00"),
      correction_invoices: [
        %{correction("200.00") | amount: eur("200.00"), issue_date: ~D[2026-02-10]}
      ],
      transactions: [%{transfer("-3440.00") | booking_date: ~D[2026-02-20]}]
    }

    assert Refund.owed(invoice(corrected)) == nil

    # Of two corrections only the one after the payment is given back.
    later = %{
      correction("100.00")
      | amount: eur("100.00"),
        issue_date: ~D[2026-02-21],
        invoice_identifier: "KOR 4/2026"
    }

    earlier = %{correction("50.00") | amount: eur("50.00"), issue_date: ~D[2026-02-10]}

    both =
      invoice(%{
        corrected
        | effective_amount: eur("-850.00"),
          correction_invoices: [earlier, later]
      })

    assert Refund.owed(both) == eur("100.00")

    assert both
           |> Refund.documents()
           |> Enum.map(&{&1.effective_amount, &1.issue_date})
           |> Enum.uniq() ==
             [{eur("-100.00"), ~D[2026-02-21]}]
  end

  test "the seller is told by what the correction states, else by the invoice" do
    account = "PL61109010140000071219812874"

    own = %{
      correction("200.00")
      | seller: "Acme Zwroty Sp. z o.o.",
        seller_display_name: "Acme Zwroty",
        account_number: account
    }

    for {correction, wanted} <- [
          {own, {account, "Acme Zwroty Sp. z o.o.", "Acme Zwroty"}},
          {correction("200.00"), {"PL27114020040000300201355387", "Acme Sp. z o.o.", "Acme"}}
        ] do
      documents =
        Refund.documents(
          invoice(%{
            seller: "Acme Sp. z o.o.",
            seller_display_name: "Acme",
            account_number: "PL27114020040000300201355387",
            effective_amount: pln("-800.00"),
            correction_invoices: [correction],
            transactions: [transfer("-1000.00")]
          })
        )

      assert [^wanted] =
               documents
               |> Enum.map(&{&1.account_number, &1.seller, &1.seller_display_name})
               |> Enum.uniq()
    end
  end

  test "an outgoing transfer is no candidate, an incoming one of the seller is" do
    invoice =
      invoice(%{
        effective_amount: pln("-800.00"),
        correction_invoices: [correction("200.00")],
        transactions: [transfer("-1000.00")]
      })

    candidates = fn amount ->
      for document <- Refund.documents(invoice),
          transaction <-
            Windowing.pre_filter_invoice_transactions(document, [Refund.mirror(transfer(amount))]),
          do: {document.id, document.invoice_identifier, transaction.creditor_name}
    end

    assert candidates.("-200.00") == []

    assert candidates.("200.00") == [
             {invoice.id, "KOR 3/2026", "Acme Sp. z o.o."},
             {invoice.id, "FV 12/2026", "Acme Sp. z o.o."}
           ]
  end

  defp invoice(attrs) do
    struct!(
      %CostInvoice{
        id: "019b0000-0000-7000-8000-000000000001",
        invoice_type: :vat,
        invoice_identifier: "FV 12/2026",
        issue_date: ~D[2026-01-10],
        due_date: ~D[2026-01-24],
        amount: pln("-1000.00"),
        effective_amount: pln("-1000.00"),
        has_original_invoice: false,
        skip_invoicing: false,
        items_list: [],
        correction_invoices: [],
        transactions: []
      },
      attrs
    )
  end

  defp correction(amount) do
    %CostInvoice{
      invoice_type: :kor,
      invoice_identifier: "KOR 3/2026",
      issue_date: ~D[2026-02-10],
      amount: pln(amount),
      items_list: [],
      reconciliation_status: :pending
    }
  end

  defp transfer(amount) do
    %Transaction{
      amount: pln(amount),
      booking_date: ~D[2026-02-12],
      debtor_name: "Acme Sp. z o.o.",
      creditor_name: "Firmowid Sp. z o.o.",
      cost_invoices_join_assoc: [%{}],
      sales_invoices_join_assoc: []
    }
  end

  defp pln(amount), do: Money.new!(:PLN, amount)
  defp eur(amount), do: Money.new!(:EUR, amount)
end
