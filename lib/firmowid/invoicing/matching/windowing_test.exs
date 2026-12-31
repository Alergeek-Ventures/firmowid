defmodule Firmowid.Invoicing.Matching.WindowingTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.Windowing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceItem

  describe "pre_filter_proposals/2" do
    @invoice %CostInvoice{
      effective_amount: Money.new!("EUR", "-100.00"),
      issue_date: ~D[2025-01-15],
      due_date: ~D[2025-02-15],
      invoice_identifier: "FV 12/01/2025",
      seller: "Acme Sp. z o.o.",
      seller_display_name: "Acme"
    }

    test "also keeps what a person may take for the payment, which automatic matching does not consider" do
      payment = fn attrs ->
        struct!(
          %Transaction{
            amount: Money.new!("EUR", "-100.00"),
            booking_date: ~D[2025-02-10],
            creditor_name: "Acme Sp. z o.o.",
            remittance_information_unstructured: "Payment"
          },
          attrs
        )
      end

      part =
        payment.(
          amount: Money.new!("EUR", "-50.00"),
          remittance_information_unstructured: "FV 12/01/2025 part 1"
        )

      early = payment.(booking_date: ~D[2024-11-16])

      early_by_card =
        payment.(
          booking_date: ~D[2024-11-16],
          amount: Money.new!("PLN", "-431.25"),
          remittance_information_unstructured: "Card 100,00EUR 4,3125"
        )

      proposed = [part, early, early_by_card]

      left_out = [
        payment.(amount: Money.new!("EUR", "-50.00")),
        # The next month's invoice of the same seller, paid for another amount.
        payment.(amount: Money.new!("EUR", "-88.00")),
        payment.(booking_date: ~D[2024-11-15]),
        payment.(booking_date: ~D[2024-11-16], amount: Money.new!("EUR", "-99.00")),
        payment.(
          amount: Money.new!("EUR", "50.00"),
          remittance_information_unstructured: "FV 12/01/2025"
        )
      ]

      assert Windowing.pre_filter_proposals(@invoice, proposed ++ left_out) == proposed
      assert Windowing.pre_filter_invoice_transactions(@invoice, proposed ++ left_out) == []
    end

    test "keeps every payment to the seller for an invoice of zero" do
      [to_seller, _to_another] =
        transactions =
        for name <- ["Acme Sp. z o.o.", "Zenith Travel"],
            do: %Transaction{
              amount: Money.new!("PLN", "-85.00"),
              booking_date: ~D[2025-02-10],
              creditor_name: name
            }

      invoice = %{@invoice | effective_amount: Money.new!("PLN", "0.00")}
      assert Windowing.pre_filter_proposals(invoice, transactions) == [to_seller]
    end
  end

  test "a part fits an invoice, but a cost takes no more than it asks for, or about as much in another currency" do
    invoice = %CostInvoice{
      effective_amount: Money.new!("PLN", "-100.00"),
      issue_date: ~D[2025-01-15]
    }

    fits? = fn invoice, currency, amount ->
      Windowing.amount_fits_link?(invoice, %Transaction{
        amount: Money.new!(currency, amount),
        booking_date: ~D[2025-01-15]
      })
    end

    assert fits?.(invoice, "PLN", "-100.00")
    assert fits?.(invoice, "PLN", "-50.00")
    refute fits?.(invoice, "PLN", "-100.01")

    partly_paid = %{invoice | unpaid_rest: Money.new!("PLN", "30.00")}
    assert fits?.(partly_paid, "PLN", "-30.00")
    refute fits?.(partly_paid, "PLN", "-100.00")

    in_euro = %{invoice | effective_amount: Money.new!("EUR", "-100.00")}
    assert fits?.(in_euro, "PLN", "-431.25")
    refute fits?.(in_euro, "PLN", "-200.00")

    sales_invoice = %SalesInvoice{
      effective_amount_due: Money.new!("PLN", "100.00"),
      outstanding_amount: Money.new!("PLN", "100.00")
    }

    assert fits?.(sales_invoice, "PLN", "50.00")
  end

  describe "pre_filter_invoice_transactions/2" do
    setup do
      cost_invoice = %CostInvoice{
        effective_amount: Money.new!("PLN", Decimal.new("100.0")),
        issue_date: ~D[2025-01-15],
        sale_date: ~D[2025-01-15],
        due_date: ~D[2025-02-15],
        invoice_identifier: "1234567890",
        description: "Test invoice"
      }

      cost_invoice_eur = %CostInvoice{
        effective_amount: Money.new!("EUR", Decimal.new("100.0")),
        issue_date: ~D[2025-01-15],
        sale_date: ~D[2025-01-15],
        due_date: ~D[2025-02-15],
        invoice_identifier: "1234567890",
        description: "Test invoice EUR"
      }

      transactions = [
        %Transaction{
          amount: Money.new!("PLN", Decimal.new("-95.0")),
          booking_date: ~D[2025-01-14]
        },
        %Transaction{
          amount: Money.new!("PLN", Decimal.new("-110.0")),
          booking_date: ~D[2025-03-20]
        },
        %Transaction{
          # changed from -105.0 to -120.0 (outside amount window)
          amount: Money.new!("PLN", Decimal.new("-120.0")),
          booking_date: ~D[2025-02-10]
        },
        %Transaction{
          amount: Money.new!("PLN", Decimal.new("-85.0")),
          booking_date: ~D[2025-02-10]
        },
        %Transaction{
          amount: Money.new!("PLN", Decimal.new("-85.0")),
          booking_date: ~D[2026-02-10]
        },
        %Transaction{
          amount: Money.new!("EUR", Decimal.new("-95.0")),
          booking_date: ~D[2025-01-14]
        }
      ]

      %{
        cost_invoice: cost_invoice,
        cost_invoice_eur: cost_invoice_eur,
        transactions: transactions
      }
    end

    test "filters transactions outside time window and amount window for PLN", %{
      cost_invoice: cost_invoice,
      transactions: transactions
    } do
      result = Windowing.pre_filter_invoice_transactions(cost_invoice, transactions)
      # Only PLN transactions in the right time and amount window
      assert Enum.all?(
               result,
               &(&1.amount |> Money.to_currency_code() |> Atom.to_string() == "PLN")
             )

      assert Enum.all?(result, &Money.negative?(&1.amount))
      assert length(result) == 2
    end

    test "filters transactions for non-PLN currency (EUR)", %{
      cost_invoice_eur: cost_invoice_eur,
      transactions: transactions
    } do
      result = Windowing.pre_filter_invoice_transactions(cost_invoice_eur, transactions)
      # Only EUR transactions in the right time and amount window
      assert Enum.any?(
               result,
               &(&1.amount |> Money.to_currency_code() |> Atom.to_string() == "EUR")
             )
    end

    test "filters transactions for SalesInvoice" do
      item =
        Ash.load!(
          %SalesInvoiceItem{
            quantity: Decimal.new("1"),
            unit_price: Decimal.new("10.0"),
            vat_rate: "23"
          },
          [:net_value, :vat_value, :gross_value],
          authorize?: false,
          actor: %{}
        )

      gross_value = Enum.reduce([item], Decimal.new(0), &Decimal.add(&2, &1.gross_value))

      sales_invoice = %SalesInvoice{
        issue_date: ~D[2025-01-01],
        due_date: ~D[2025-01-31],
        currency: "PLN",
        sales_invoice_items: [item],
        gross_value: gross_value,
        effective_amount_due: Money.new!("PLN", gross_value),
        outstanding_amount: Money.new!("PLN", gross_value)
      }

      transactions = [
        %Transaction{
          booking_date: ~D[2023-01-15],
          amount: Money.new!("PLN", Decimal.new("10.0"))
        },
        %Transaction{
          booking_date: ~D[2024-12-01],
          amount: Money.new!("PLN", Decimal.new("10.0"))
        },
        %Transaction{
          booking_date: ~D[2025-01-15],
          amount: Money.new!("PLN", Decimal.new("12.3"))
        },
        %Transaction{
          booking_date: ~D[2025-03-15],
          amount: Money.new!("PLN", Decimal.new("10.0"))
        },
        %Transaction{
          booking_date: ~D[2027-01-15],
          amount: Money.new!("PLN", Decimal.new("10.0"))
        }
      ]

      result =
        Windowing.pre_filter_invoice_transactions(
          sales_invoice,
          transactions
        )

      assert length(result) == 1
      assert Enum.all?(result, &(Money.to_decimal(&1.amount) == Decimal.new("12.3")))

      assert Enum.all?(
               result,
               &(&1.amount |> Money.to_currency_code() |> Atom.to_string() == "PLN")
             )
    end

    test "keeps the same days of a list and of an index: 30 before the issue date to 60 after the due date",
         %{
           cost_invoice: cost_invoice
         } do
      transactions =
        for date <- [~D[2024-12-15], ~D[2024-12-16], ~D[2025-04-16], ~D[2025-04-17]],
            do: %Transaction{amount: Money.new!("PLN", "-100.00"), booking_date: date}

      for source <- [transactions, Windowing.index(transactions)] do
        assert [%{booking_date: ~D[2024-12-16]}, %{booking_date: ~D[2025-04-16]}] =
                 Windowing.pre_filter_invoice_transactions(cost_invoice, source)
      end
    end

    test "counts the last day from the issue date when the due date is before it", %{
      cost_invoice: cost_invoice
    } do
      invoice = %{cost_invoice | due_date: ~D[1970-01-01]}

      [_too_early, first, last, _too_late] =
        transactions =
        for date <- [~D[2024-12-15], ~D[2024-12-16], ~D[2025-03-16], ~D[2025-03-17]],
            do: %Transaction{amount: Money.new!("PLN", "-100.00"), booking_date: date}

      for source <- [transactions, Windowing.index(transactions)] do
        assert Windowing.pre_filter_invoice_transactions(invoice, source) == [first, last]
      end
    end

    test "believes a due date a day before the issue date", %{cost_invoice: cost_invoice} do
      invoice = %{cost_invoice | due_date: ~D[2025-01-14]}

      [last, _too_late] =
        transactions =
        for date <- [~D[2025-03-15], ~D[2025-03-16]],
            do: %Transaction{amount: Money.new!("PLN", "-100.00"), booking_date: date}

      assert Windowing.pre_filter_invoice_transactions(invoice, transactions) == [last]
    end

    test "keeps amounts up to 10% away from the invoice's", %{cost_invoice: cost_invoice} do
      [_too_low, lowest, highest, _too_high] =
        transactions =
        for amount <- ["-89.99", "-90.00", "-110.00", "-110.01"],
            do: %Transaction{amount: Money.new!("PLN", amount), booking_date: ~D[2025-02-10]}

      assert Windowing.pre_filter_invoice_transactions(cost_invoice, transactions) == [
               lowest,
               highest
             ]
    end

    test "keeps a later payment that names the invoice, up to 180 days after the due date", %{
      cost_invoice: cost_invoice
    } do
      [named, _too_late, _unnamed] =
        transactions =
        for {date, title} <- [
              {~D[2025-08-14], "Invoice 1234567890"},
              {~D[2025-08-15], "Invoice 1234567890"},
              {~D[2025-08-14], "Invoice"}
            ],
            do: %Transaction{
              amount: Money.new!("PLN", "-100.00"),
              booking_date: date,
              remittance_information_unstructured: title
            }

      for source <- [transactions, Windowing.index(transactions)] do
        assert Windowing.pre_filter_invoice_transactions(cost_invoice, source) == [named]
      end
    end

    test "takes no amount in the title for the invoice's number", %{cost_invoice: cost_invoice} do
      invoice = %{cost_invoice | invoice_identifier: "FV 100"}

      [named, _amount] =
        late =
        for title <- ["FV 100, 100,00 PLN", "Faktura 100,00 PLN"],
            do: %Transaction{
              amount: Money.new!("PLN", "-100.00"),
              booking_date: ~D[2025-08-14],
              remittance_information_unstructured: title
            }

      assert Windowing.pre_filter_invoice_transactions(invoice, late) == [named]

      # Nor is the transfer proposed for that invoice when it asks for another amount.
      invoice = %{invoice | effective_amount: Money.new!("PLN", "-500.00")}
      [named, _amount] = in_window = Enum.map(late, &%{&1 | booking_date: ~D[2025-02-10]})
      assert Windowing.pre_filter_proposals(invoice, in_window) == [named]
    end

    test "reads no title of a later payment for another amount", %{cost_invoice: cost_invoice} do
      # Reading a title that is no text would raise.
      late = %Transaction{
        amount: Money.new!("PLN", "-500.00"),
        booking_date: ~D[2025-08-14],
        remittance_information_unstructured: :unread
      }

      assert Windowing.pre_filter_invoice_transactions(cost_invoice, [late]) == []
    end

    test "asks for no rate of a transfer that its date and title leave out", %{
      cost_invoice: cost_invoice
    } do
      # The rates of the tests have no such currency, so asking for one would raise.
      transactions =
        for date <- [~D[2024-12-01], ~D[2025-06-01]],
            do: %Transaction{amount: Money.new!("AED", "-100.00"), booking_date: date}

      assert Windowing.pre_filter_invoice_transactions(cost_invoice, transactions) == []
      assert Windowing.pre_filter_proposals(cost_invoice, transactions) == []
    end

    test "compares amounts in one currency without a rate", %{cost_invoice: cost_invoice} do
      # The rates of the tests have no such currency, so asking for one would raise.
      invoice = %{cost_invoice | effective_amount: Money.new!("AED", "-100.00")}

      [_too_low, lowest] =
        transactions =
        for amount <- ["-89.99", "-90.00"],
            do: %Transaction{amount: Money.new!("AED", amount), booking_date: ~D[2025-02-10]}

      assert Windowing.pre_filter_invoice_transactions(invoice, transactions) == [lowest]
    end

    test "keeps outgoing transfers for a cost and incoming ones for a sale", %{
      cost_invoice: cost_invoice
    } do
      [outgoing, incoming] =
        transactions =
        for amount <- ["-100.00", "100.00"],
            do: %Transaction{amount: Money.new!("PLN", amount), booking_date: ~D[2025-02-10]}

      sales_invoice = %SalesInvoice{
        issue_date: ~D[2025-01-15],
        due_date: ~D[2025-02-15],
        effective_amount_due: Money.new!("PLN", "100.00"),
        outstanding_amount: Money.new!("PLN", "100.00")
      }

      assert Windowing.pre_filter_invoice_transactions(cost_invoice, transactions) == [outgoing]
      assert Windowing.pre_filter_invoice_transactions(sales_invoice, transactions) == [incoming]
    end
  end
end
