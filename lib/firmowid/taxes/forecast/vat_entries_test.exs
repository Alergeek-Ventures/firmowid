defmodule Firmowid.Taxes.Forecast.VatEntriesTest do
  @moduledoc """
  Tests the PLN VAT the forecast counts with when a document states its own.
  """

  use ExUnit.Case, async: true

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Taxes.Forecast.VatEntries

  # 100.00 EUR at 23% is 23.00 EUR of VAT, 92.00 PLN at 4.00, while the document states 92.01 PLN.
  defp imported_invoice do
    %{
      id: "invoice",
      ksef_invoice_kind: :vat,
      currency: "EUR",
      sale_date: ~D[2026-02-10],
      issue_date: ~D[2026-02-10],
      is_cash_account: false,
      gross_value: Decimal.new("123.00"),
      vat_value: Decimal.new("23.00"),
      stated_vat_pln: %{:P_14_1 => Decimal.new("92.01")},
      sales_invoice_items: [item(Decimal.new("23.00"))],
      corrections: []
    }
  end

  defp item(vat, rate \\ Decimal.new("4.0")) do
    %{
      vat_value: vat,
      net_value: Decimal.new("100.00"),
      vat_rate: "23",
      currency_rate: rate
    }
  end

  # A correction Firmowid issues for the imported invoice: zero quantities, no stated VAT in PLN.
  defp cancellation(invoice) do
    %{
      id: "correction",
      ksef_invoice_kind: :kor,
      invoice_number: "KOR/1",
      currency: "EUR",
      correction_effect: :issue_date,
      issue_date: ~D[2026-02-11],
      stated_vat_pln: nil,
      vat_value: Decimal.new(0),
      sales_invoice_items: [item(Decimal.new(0))],
      corrected_invoice: invoice
    }
  end

  test "counts the PLN VAT an imported invoice states for itself" do
    assert [entry] = VatEntries.build([imported_invoice()], [], false)

    assert entry.amount == Decimal.new("92.01")
    assert entry.date == ~D[2026-02-10]
  end

  test "a settlement invoice leaves out the VAT its advance already paid" do
    settlement = %{
      id: "settlement",
      ksef_invoice_kind: :settlement,
      currency: "PLN",
      sale_date: ~D[2026-02-10],
      is_cash_account: false,
      gross_value: Decimal.new("246.00"),
      vat_value: Decimal.new("46.00"),
      stated_vat_pln: nil,
      sales_invoice_items: [item(Decimal.new("46.00"))],
      settlement_entries: [
        %{
          kind: :deduction,
          amount: Decimal.new("123.00"),
          advance_invoice: %SalesInvoice{
            id: "advance",
            corrections: [],
            collective_correction_shares: [],
            currency: "PLN",
            net_value: Decimal.new("100.00"),
            vat_value: Decimal.new("23.00"),
            gross_value: Decimal.new("123.00"),
            stated_vat_pln: nil,
            sales_invoice_items: [item(Decimal.new("23.00"))]
          }
        }
      ],
      corrections: []
    }

    assert [entry] = VatEntries.build([settlement], [], false)

    assert entry.amount == Decimal.new("23.00")
  end

  test "a settlement invoice in another currency converts the remainder at its own rate" do
    settlement = %{
      id: "settlement",
      ksef_invoice_kind: :settlement,
      currency: "EUR",
      sale_date: ~D[2026-02-10],
      is_cash_account: false,
      gross_value: Decimal.new("123.00"),
      vat_value: Decimal.new("23.00"),
      stated_vat_pln: nil,
      sales_invoice_items: [item(Decimal.new("23.00"), Decimal.new("4.30"))],
      settlement_entries: [
        %{
          kind: :deduction,
          amount: Decimal.new("123.00"),
          advance_invoice: %SalesInvoice{
            id: "advance",
            corrections: [],
            collective_correction_shares: [],
            currency: "EUR",
            gross_value: Decimal.new("123.00"),
            vat_value: Decimal.new("23.00"),
            stated_vat_pln: nil,
            sales_invoice_items: [item(Decimal.new("23.00"), Decimal.new("4.25"))]
          }
        }
      ],
      corrections: []
    }

    # The advance's 23.00 EUR converts at 4.25, while nothing of the ROZ's 23.00 EUR is left to
    # convert at its own 4.30.
    assert [entry] = VatEntries.build([settlement], [], false)

    assert Decimal.equal?(entry.amount, Decimal.new(0))
  end

  # Under cash accounting VAT waits for the payment, and an earlier overpayment already made it.
  test "an overpaid cost invoice counts its VAT without a transfer" do
    invoice = %{
      invoice_type: :vat,
      amount: Money.new(:PLN, "30.00"),
      vat_amount: Decimal.new("18.70"),
      original_invoice: nil,
      transactions: [],
      sale_date: ~D[2026-02-10],
      issue_date: ~D[2026-02-10],
      ksef_permanent_storage_date: nil
    }

    assert VatEntries.build([], [invoice], true) == [
             %{side: :input, amount: Decimal.new("18.70"), date: ~D[2026-02-10]}
           ]

    assert VatEntries.build([], [%{invoice | invoice_type: :roz}], true) == []
  end

  # KSeF's storage time is saved in UTC, while the tax month changes at Polish midnight.
  test "a cost invoice counts on the day KSeF stored it in Poland" do
    for {stored_at, date} <- [
          {~N[2026-05-31 21:30:00], ~D[2026-05-31]},
          {~N[2026-05-31 22:30:00], ~D[2026-06-01]},
          {~N[2026-01-31 22:30:00], ~D[2026-01-31]},
          {~N[2026-01-31 23:30:00], ~D[2026-02-01]}
        ] do
      invoice = %{
        vat_amount: Decimal.new("23.00"),
        sale_date: ~D[2026-01-10],
        issue_date: ~D[2026-01-10],
        ksef_permanent_storage_date: stored_at
      }

      assert VatEntries.build([], [invoice], false) == [
               %{side: :input, amount: Decimal.new("23.00"), date: date}
             ]
    end
  end

  test "under cash accounting a transfer counts only with the part that pays the invoice" do
    invoice = %{
      id: "invoice",
      ksef_invoice_kind: :vat,
      currency: "PLN",
      sale_date: ~D[2026-02-10],
      is_cash_account: true,
      gross_value: Decimal.new("246.00"),
      vat_value: Decimal.new("46.00"),
      stated_vat_pln: nil,
      sales_invoice_items: [item(Decimal.new("46.00"))],
      settlement_entries: [],
      corrections: [],
      transactions: [
        %{id: "shared", amount: Money.new(:PLN, "1000.00"), booking_date: ~D[2026-03-05]}
      ],
      transactions_join_assoc: [
        %{transaction_id: "shared", amount: Money.new(:PLN, "123.00")}
      ]
    }

    assert [%{side: :output, date: ~D[2026-03-05], amount: amount}] =
             VatEntries.build([invoice], [], false)

    assert Decimal.equal?(amount, Decimal.new("23.00"))
  end

  test "counts an invoice under the margin scheme in the months it is paid in under cash accounting" do
    invoice = %{
      ksef_invoice_kind: :vat,
      margin_scheme: :travel_agency,
      sale_date: ~D[2026-02-10],
      is_cash_account: true,
      currency: "PLN",
      gross_value: Decimal.new("1000.00"),
      settlement_entries: [],
      transactions_join_assoc: [],
      transactions: [
        %{id: "first", booking_date: ~D[2026-03-05], amount: Money.new!(:PLN, "600.00")},
        %{id: "second", booking_date: ~D[2026-05-06], amount: Money.new!(:PLN, "500.00")}
      ]
    }

    # A later transfer pays what a correction added, which counts on the day of the correction.
    [first, second] = invoice.transactions
    paid_at_once = [%{first | amount: Money.new!(:PLN, "1000.00")}, second]

    months =
      for month <- 2..5, do: Date.range(Date.new!(2026, month, 1), Date.new!(2026, month, 28))

    count = fn invoice -> Enum.map(months, &VatEntries.margin_scheme_count([invoice], [&1])) end

    assert count.(invoice) == [0, 1, 0, 1]
    assert VatEntries.margin_scheme_count([invoice], months) == 1
    assert count.(%{invoice | transactions: paid_at_once}) == [0, 1, 0, 0]
    assert count.(%{invoice | transactions: []}) == [0, 0, 0, 0]
    assert count.(%{invoice | is_cash_account: false}) == [1, 0, 0, 0]
  end

  test "under cash accounting a transfer for several costs counts only with the part of each" do
    shared = %{
      id: "shared",
      amount: Money.new(:PLN, "-1000.00"),
      booking_date: ~D[2026-03-05],
      cost_invoices_join_assoc: [
        %{cost_invoice_id: "invoice", amount: Money.new(:PLN, "123.00")},
        %{cost_invoice_id: "other", amount: Money.new(:PLN, "877.00")}
      ]
    }

    invoice = %{
      id: "invoice",
      invoice_type: :vat,
      amount: Money.new(:PLN, "-246.00"),
      vat_amount: Decimal.new("46.00"),
      original_invoice: nil,
      transactions: [shared],
      sale_date: ~D[2026-02-10],
      issue_date: ~D[2026-02-10],
      ksef_permanent_storage_date: nil
    }

    assert [%{side: :input, date: ~D[2026-03-05], amount: amount}] =
             VatEntries.build([], [invoice], true)

    assert Decimal.equal?(amount, Decimal.new("23.00"))
  end

  test "a correction to zero of an imported invoice leaves no VAT" do
    invoice = imported_invoice()
    entries = VatEntries.build([invoice, cancellation(invoice)], [], false)

    assert [_, cancellation] = entries
    assert cancellation.amount == Decimal.new("-92.01")

    assert Decimal.equal?(Enum.reduce(entries, Decimal.new(0), &Decimal.add(&1.amount, &2)), 0)
  end
end
