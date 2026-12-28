defmodule Firmowid.Invoicing.Matching.ParametrizedResultTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.Matching.RegressionPredictor
  alias Firmowid.Invoicing.SalesInvoice

  describe "the KSeF number in the transfer title" do
    @ksef_number "1234567890-20260101-0123456789AB-CD"

    test "is recognised as the invoice identifier however the bank writes it" do
      for {title, ksef_number, present} <- [
            {"Payment #{@ksef_number}", @ksef_number, 1.0},
            {"payment 1234567890202601010123456789abcd", @ksef_number, 1.0},
            {"Payment 1234567890-20260101-012345 6789AB-CD", @ksef_number, 1.0},
            # Recognised among others; whether the transfer settles the invoice is not decided here.
            {"1234567890-20260102-AAAAAAAAAAAA-01 #{@ksef_number} 1234567890-20260103-BBBBBBBBBBBB-02", @ksef_number,
             1.0},
            {"Payment 1234567890-20260101-0123456789AB-CE", @ksef_number, 0.0},
            {"Payment", nil, 0.0},
            {"Payment", "", 0.0},
            {nil, @ksef_number, 0.0}
          ] do
        result =
          ParametrizedResult.generate_parametrized_result(invoice(ksef_number), transfer(title))

        assert {title, result.invoice_identifier_present_in_remittance_information_unstructured} ==
                 {title, present}
      end
    end

    test "alone lets an exact payment match on its own" do
      confident? = fn title ->
        @ksef_number
        |> invoice()
        |> ParametrizedResult.generate_parametrized_result(transfer(title))
        |> RegressionPredictor.score()
        |> RegressionPredictor.confident_match?()
      end

      refute confident?.("Payment")
      assert confident?.(@ksef_number)
    end

    defp invoice(ksef_number) do
      %SalesInvoice{
        effective_buyer_display_name_label: "Acme Corp",
        issue_date: ~D[2026-01-01],
        invoice_number: "FV/77/2026",
        ksef_number: ksef_number,
        effective_amount_due: Money.new!("PLN", "246.00"),
        outstanding_amount: Money.new!("PLN", "246.00")
      }
    end

    defp transfer(title) do
      %Transaction{
        debtor_name: "Acme Corp",
        booking_date: ~D[2026-01-11],
        amount: Money.new!("PLN", "246.00"),
        remittance_information_unstructured: title
      }
    end
  end

  describe "generate_parametrized_result/2" do
    test "compares names and accounts as Akin does with the texts themselves" do
      for {name, creditor} <- [
            {"Żabka Polska sp. z o.o.", "ZABKA POLSKA SPÓŁKA Z OGRANICZONĄ ODPOWIEDZIALNOŚCIĄ"},
            {"L'Oréal & Synowie", "LOREAL  SYNOWIE"},
            {"ACME—Usługi №5", "Acme Usługi 5"}
          ] do
        invoice = %CostInvoice{
          seller_display_name: name,
          account_number: "PL 61 1090 1014 0000 0712 1981 2874",
          due_date: ~D[2025-01-15],
          issue_date: ~D[2025-01-01],
          effective_amount: Money.new!("PLN", "1000.00")
        }

        transaction = %Transaction{
          creditor_name: creditor,
          creditor_account: "PL61109010140000071219812874",
          booking_date: ~D[2025-01-20],
          amount: Money.new!("PLN", "-1000.00")
        }

        result = ParametrizedResult.generate_parametrized_result(invoice, transaction)

        assert result.transaction_side_similarity ==
                 Akin.compare(creditor, name, algorithms: ["jaro_winkler"]).jaro_winkler
      end
    end

    test "generates parametrized result with all similarity metrics" do
      cost_invoice = %CostInvoice{
        seller_display_name: "Test Company Ltd",
        account_number: "PL61109010140000071219812874",
        due_date: ~D[2025-01-15],
        effective_amount: Money.new!("PLN", Decimal.new("1000.00")),
        issue_date: ~D[2025-01-01]
      }

      transaction = %Transaction{
        creditor_name: "Test Company Limited",
        creditor_account: "PL61109010140000071219812874",
        booking_date: ~D[2025-01-20],
        amount: Money.new!("PLN", Decimal.new("1000.00")),
        remittance_information_unstructured: "Payment for invoice PLN 1000"
      }

      result = ParametrizedResult.generate_parametrized_result(cost_invoice, transaction)

      # Verify all required fields are present
      assert result.days_lag_le_3 == 0.0
      assert result.days_lag_le_7 == 1.0
      assert result.days_lag_le_30 == 0.0
      assert result.days_lag_gt_30 == 0.0
      assert_in_delta(result.signed_amount_match, 1.0, 0.0001)

      # Verify similarity metrics are calculated (should be floats between 0 and 1)
      assert is_float(result.transaction_side_similarity)
      assert result.transaction_side_similarity >= 0.0
      assert result.transaction_side_similarity <= 1.0

      assert is_float(result.bank_account_similarity)
      assert result.bank_account_similarity >= 0.0
      assert result.bank_account_similarity <= 1.0

      # Verify new fields
      assert result.is_same_currency == 1.0
      assert result.amount_present_in_remittance_information_unstructured == 1.0
    end

    test "handles different currencies and amounts" do
      cost_invoice = %CostInvoice{
        seller_display_name: "Foreign Company",
        account_number: "DE89370400440532013000",
        due_date: ~D[2025-01-15],
        effective_amount: Money.new!("EUR", Decimal.new("500.00")),
        issue_date: ~D[2025-01-01]
      }

      transaction = %Transaction{
        creditor_name: "Foreign Company",
        creditor_account: "DE89370400440532013000",
        booking_date: ~D[2025-01-10],
        amount: Money.new!("PLN", Decimal.new("2000.00")),
        remittance_information_unstructured: "Payment for services"
      }

      result = ParametrizedResult.generate_parametrized_result(cost_invoice, transaction)

      assert result.days_lag_le_3 == 0.0
      assert result.days_lag_le_7 == 1.0
      assert result.days_lag_le_30 == 0.0
      assert result.days_lag_gt_30 == 0.0

      # Signed amount match should be a positive ratio (2000 PLN / (500 EUR in PLN))
      # Mock rates use Money-compatible format: EUR rate = 0.2380442286 (units of EUR per 1 PLN)
      # So 1 EUR = 1/0.2380442286 = 4.2009 PLN
      # 500 EUR = 500 / 0.2380442286 = 2100.45 PLN
      # expected_ratio = 2000 / 2100.45 = 0.9522
      eur_rate = 0.2380442286
      inv_amount_pln = 500 / eur_rate
      expected_ratio = 2000 / inv_amount_pln
      assert_in_delta(result.signed_amount_match, expected_ratio, 0.0001)

      # Verify new fields
      assert result.is_same_currency == 0.0
      assert result.amount_present_in_remittance_information_unstructured == 0.0
    end

    test "handles exact matches" do
      cost_invoice = %CostInvoice{
        seller_display_name: "Exact Match Corp",
        account_number: "PL61109010140000071219812874",
        due_date: ~D[2025-01-15],
        effective_amount: Money.new!("PLN", Decimal.new("1000.00")),
        issue_date: ~D[2025-01-01]
      }

      transaction = %Transaction{
        creditor_name: "Exact Match Corp",
        creditor_account: "PL61109010140000071219812874",
        booking_date: ~D[2025-01-15],
        amount: Money.new!("PLN", Decimal.new("1000.00")),
        remittance_information_unstructured: "Invoice PLN 1000 payment"
      }

      result = ParametrizedResult.generate_parametrized_result(cost_invoice, transaction)

      assert result.days_lag_le_3 == 1.0
      assert result.days_lag_le_7 == 0.0
      assert result.days_lag_le_30 == 0.0
      assert result.days_lag_gt_30 == 0.0
      assert_in_delta(result.signed_amount_match, 1.0, 0.0001)

      # Exact matches should have high similarity scores
      assert result.transaction_side_similarity > 0.9
      assert result.bank_account_similarity > 0.9

      # Verify new fields
      assert result.is_same_currency == 1.0
      assert result.amount_present_in_remittance_information_unstructured == 1.0
    end

    test "handles completely different strings" do
      cost_invoice = %CostInvoice{
        seller_display_name: "Company A",
        account_number: "PL61109010140000071219812874",
        due_date: ~D[2025-01-15],
        effective_amount: Money.new!("PLN", Decimal.new("1000.00")),
        issue_date: ~D[2025-01-01]
      }

      transaction = %Transaction{
        creditor_name: "Completely Different XYZ",
        creditor_account: "DE89370400440532013000",
        booking_date: ~D[2025-01-15],
        amount: Money.new!("PLN", Decimal.new("1000.00")),
        remittance_information_unstructured: "Random payment"
      }

      result = ParametrizedResult.generate_parametrized_result(cost_invoice, transaction)

      assert result.days_lag_le_3 == 1.0
      assert result.days_lag_le_7 == 0.0
      assert result.days_lag_le_30 == 0.0
      assert result.days_lag_gt_30 == 0.0
      assert_in_delta(result.signed_amount_match, 1.0, 0.0001)

      # Different strings should have lower similarity scores
      assert result.bank_account_similarity < 0.5

      assert result.is_same_currency == 1.0
      assert result.amount_present_in_remittance_information_unstructured == 0.0
    end

    test "handles empty strings" do
      cost_invoice = %CostInvoice{
        seller_display_name: "",
        account_number: "",
        due_date: ~D[2025-01-15],
        effective_amount: Money.new!("PLN", Decimal.new("1000.00")),
        issue_date: ~D[2025-01-01]
      }

      transaction = %Transaction{
        creditor_name: "",
        creditor_account: "",
        booking_date: ~D[2025-01-15],
        amount: Money.new!("PLN", Decimal.new("1000.00")),
        remittance_information_unstructured: ""
      }

      result = ParametrizedResult.generate_parametrized_result(cost_invoice, transaction)

      # Should not crash and should return valid similarity scores
      assert result.transaction_side_similarity == 0.0
      assert result.bank_account_similarity == 0.0

      assert result.is_same_currency == 1.0
      assert result.amount_present_in_remittance_information_unstructured == 0.0
    end

    test "handles nil values gracefully" do
      cost_invoice = %CostInvoice{
        seller_display_name: nil,
        account_number: nil,
        due_date: ~D[2025-01-15],
        effective_amount: Money.new!("PLN", Decimal.new("1000.00")),
        issue_date: ~D[2025-01-01]
      }

      transaction = %Transaction{
        creditor_name: "Test Company",
        creditor_account: "PL61109010140000071219812874",
        booking_date: ~D[2025-01-15],
        amount: Money.new!("PLN", Decimal.new("1000.00")),
        remittance_information_unstructured: nil
      }

      # Should not crash when encountering nil values
      result = ParametrizedResult.generate_parametrized_result(cost_invoice, transaction)

      assert result.transaction_side_similarity == 0.0
      assert result.bank_account_similarity == 0.0
    end

    test "amount_present_in_remittance_information_unstructured with various scenarios" do
      cost_invoice = %CostInvoice{
        seller_display_name: "Test Company",
        account_number: "PL61109010140000071219812874",
        due_date: ~D[2025-01-15],
        effective_amount: Money.new!("PLN", Decimal.new("1234.56")),
        issue_date: ~D[2025-01-01]
      }

      # Test case 1: Amount and currency present
      transaction1 = %Transaction{
        creditor_name: "Test Company",
        creditor_account: "PL61109010140000071219812874",
        booking_date: ~D[2025-01-15],
        amount: Money.new!("PLN", Decimal.new("1234.56")),
        remittance_information_unstructured: "Payment PLN 1234"
      }

      result1 = ParametrizedResult.generate_parametrized_result(cost_invoice, transaction1)
      assert result1.amount_present_in_remittance_information_unstructured == 1.0

      # Test case 2: Only currency present, amount missing
      transaction2 = %Transaction{
        creditor_name: "Test Company",
        creditor_account: "PL61109010140000071219812874",
        booking_date: ~D[2025-01-15],
        amount: Money.new!("PLN", Decimal.new("1234.56")),
        remittance_information_unstructured: "Payment PLN"
      }

      result2 = ParametrizedResult.generate_parametrized_result(cost_invoice, transaction2)
      assert result2.amount_present_in_remittance_information_unstructured == 0.0

      # Test case 3: Only amount present, currency missing
      transaction3 = %Transaction{
        creditor_name: "Test Company",
        creditor_account: "PL61109010140000071219812874",
        booking_date: ~D[2025-01-15],
        amount: Money.new!("PLN", Decimal.new("1234.56")),
        remittance_information_unstructured: "Payment 1234"
      }

      result3 = ParametrizedResult.generate_parametrized_result(cost_invoice, transaction3)
      assert result3.amount_present_in_remittance_information_unstructured == 0.0

      # Test case 4: Neither amount nor currency present
      transaction4 = %Transaction{
        creditor_name: "Test Company",
        creditor_account: "PL61109010140000071219812874",
        booking_date: ~D[2025-01-15],
        amount: Money.new!("PLN", Decimal.new("1234.56")),
        remittance_information_unstructured: "Payment for services"
      }

      result4 = ParametrizedResult.generate_parametrized_result(cost_invoice, transaction4)
      assert result4.amount_present_in_remittance_information_unstructured == 0.0

      # Test case 5: Different currency
      transaction5 = %Transaction{
        creditor_name: "Test Company",
        creditor_account: "PL61109010140000071219812874",
        booking_date: ~D[2025-01-15],
        amount: Money.new!("EUR", Decimal.new("1234.56")),
        remittance_information_unstructured: "Payment EUR 1234"
      }

      result5 = ParametrizedResult.generate_parametrized_result(cost_invoice, transaction5)
      assert result5.amount_present_in_remittance_information_unstructured == 0.0
      assert result5.is_same_currency == 0.0
    end

    test "the title holds the amount only when it stands there as a number of its own" do
      for {title, amount, present} <- [
            {"Payment PLN 1234", "1234.56", 1.0},
            {"1 234,56 PLN", "1234.56", 1.0},
            {"1.234,56 PLN", "1234.56", 1.0},
            {"1,234.56 PLN", "1234.56", 1.0},
            {"PLN1234.56", "1234.56", 1.0},
            {"FV 1/2026 250 PLN", "250.00", 1.0},
            {"FV/PAID/1 250 PLN", "250.00", 1.0},
            {"-49.99 PLN", "49.99", 1.0},
            {"kwota 49,99PLN", "49.99", 1.0},
            {"Zapłata 100 PLN.", "100.00", 1.0},
            {"Zapłata 100,- PLN", "100.00", 1.0},
            {"FV 1/2026 1234,5 PLN", "1234.50", 1.0},
            {"100,0 PLN", "100.00", 1.0},
            # A part of an invoice number, of a date, of another amount or a VAT rate.
            {"FV 7/2026 PLN", "20.00", 0.0},
            {"2026-01-20 PLN", "20.00", 0.0},
            {"FV 1490 PLN", "49.00", 0.0},
            {"FV 49/2026 PLN", "49.00", 0.0},
            {"49,50 PLN", "49.00", 0.0},
            {"1234,55 PLN", "1234.50", 0.0},
            {"1234,5 PLN", "1234.05", 0.0},
            {"1.49 PLN", "49.00", 0.0},
            {"FV 7/2026 PLN", "2026.00", 0.0},
            {"12.01.2026 PLN", "12.00", 0.0},
            {"12.01.2026 PLN", "12.01", 0.0},
            {"VAT 23% PLN", "23.00", 0.0},
            {"/VAT/23,00/IDC/1/INV/FV 1 PLN", "23.00", 0.0}
          ] do
        amount = Money.new!("PLN", "-" <> amount)

        invoice = %CostInvoice{
          seller_display_name: "Acme",
          due_date: ~D[2026-01-15],
          effective_amount: amount
        }

        transaction = %Transaction{
          creditor_name: "Acme",
          booking_date: ~D[2026-01-15],
          amount: amount,
          remittance_information_unstructured: title
        }

        result = ParametrizedResult.generate_parametrized_result(invoice, transaction)

        assert {title, amount, result.amount_present_in_remittance_information_unstructured} ==
                 {title, amount, present}
      end
    end
  end

  describe "edge cases" do
    test "a KSeF number in the title does not read as the number of another invoice" do
      transaction = %Transaction{
        creditor_name: "Acme",
        booking_date: ~D[2026-01-15],
        amount: Money.new!("PLN", "-100.00"),
        remittance_information_unstructured:
          CostInvoice.transfer_title(%{
            ksef_number: "1234567890-20260101-0A7B3C9D1E2F-4A",
            invoice_identifier: "FV/1/2026"
          })
      }

      for {identifier, present} <- [{"FV/1/2026", 1.0}, {"7", 0.0}] do
        invoice = %CostInvoice{
          seller_display_name: "Acme",
          due_date: ~D[2026-01-15],
          issue_date: ~D[2026-01-01],
          effective_amount: Money.new!("PLN", "-100.00"),
          invoice_identifier: identifier
        }

        assert ParametrizedResult.generate_parametrized_result(invoice, transaction).invoice_identifier_present_in_remittance_information_unstructured ==
                 present
      end
    end

    test "handles IBAN normalization in similarity calculations" do
      cost_invoice = %CostInvoice{
        seller_display_name: "Test Company",
        account_number: "PL61 1090 1014 0000 0712 1981 2874",
        due_date: ~D[2025-01-15],
        effective_amount: Money.new!("PLN", Decimal.new("1000.00")),
        issue_date: ~D[2025-01-01]
      }

      transaction = %Transaction{
        creditor_name: "Test Company",
        creditor_account: "PL61109010140000071219812874",
        booking_date: ~D[2025-01-15],
        amount: Money.new!("PLN", Decimal.new("1000.00")),
        remittance_information_unstructured: "Payment"
      }

      result = ParametrizedResult.generate_parametrized_result(cost_invoice, transaction)

      # Should handle IBAN normalization and give high similarity for same account
      assert result.bank_account_similarity > 0.9
      assert result.is_same_currency == 1.0
    end

    test "handles large date differences" do
      cost_invoice = %CostInvoice{
        seller_display_name: "Test Company",
        account_number: "PL61109010140000071219812874",
        due_date: ~D[2025-01-15],
        effective_amount: Money.new!("PLN", Decimal.new("1000.00")),
        issue_date: ~D[2025-01-01]
      }

      transaction = %Transaction{
        creditor_name: "Test Company",
        creditor_account: "PL61109010140000071219812874",
        booking_date: ~D[2025-12-15],
        amount: Money.new!("PLN", Decimal.new("1000.00")),
        remittance_information_unstructured: "Payment"
      }

      result = ParametrizedResult.generate_parametrized_result(cost_invoice, transaction)

      # Should calculate large positive difference
      assert result.days_lag_le_3 == 0.0
      assert result.days_lag_le_7 == 0.0
      assert result.days_lag_le_30 == 0.0
      assert result.days_lag_gt_30 == 1.0
      assert result.is_same_currency == 1.0
    end

    test "handles large amount differences" do
      cost_invoice = %CostInvoice{
        seller_display_name: "Test Company",
        account_number: "PL61109010140000071219812874",
        due_date: ~D[2025-01-15],
        effective_amount: Money.new!("PLN", Decimal.new("1000000.00")),
        issue_date: ~D[2025-01-01]
      }

      transaction = %Transaction{
        creditor_name: "Test Company",
        creditor_account: "PL61109010140000071219812874",
        booking_date: ~D[2025-01-15],
        amount: Money.new!("PLN", Decimal.new("100.00")),
        remittance_information_unstructured: "Payment"
      }

      result = ParametrizedResult.generate_parametrized_result(cost_invoice, transaction)

      # Should calculate large amount difference
      # Should be a very small ratio (100/1000000 = 0.0001)
      assert_in_delta(result.signed_amount_match, 0.0001, 0.00001)
      assert result.is_same_currency == 1.0
    end
  end

  describe "SalesInvoice integration" do
    test "generates parametrized result for SalesInvoice end-to-end" do
      item =
        Ash.load!(
          %Firmowid.Invoicing.SalesInvoiceItem{
            name: "Service",
            quantity: Decimal.new("2"),
            unit_price: Decimal.new("100.00"),
            vat_rate: "23"
          },
          [:net_value, :vat_value, :gross_value],
          authorize?: false,
          actor: %{}
        )

      gross_value = Enum.reduce([item], Decimal.new(0), &Decimal.add(&2, &1.gross_value))

      sales_invoice = %SalesInvoice{
        buyer_display_name: "Acme Corp",
        effective_buyer_display_name_label: "Acme Corp",
        seller_account_number: "PL61109010140000071219812874",
        issue_date: ~D[2025-01-01],
        currency: "PLN",
        invoice_number: "FV/2025/01/01",
        sales_invoice_items: [item],
        gross_value: gross_value,
        effective_amount_due: Money.new!("PLN", gross_value),
        outstanding_amount: Money.new!("PLN", gross_value)
      }

      transaction = %Transaction{
        debtor_name: "Acme Corp",
        debtor_account: "PL61109010140000071219812874",
        booking_date: ~D[2025-01-02],
        amount: Money.new!("PLN", Decimal.new("246.00")),
        remittance_information_unstructured: "FV/2025/01/01 PLN 246"
      }

      result =
        ParametrizedResult.generate_parametrized_result(
          sales_invoice,
          transaction
        )

      assert is_struct(result)
      assert result.days_lag_le_3 == 1.0
      assert result.days_lag_le_7 == 0.0
      assert result.days_lag_le_30 == 0.0
      assert result.days_lag_gt_30 == 0.0
      assert result.is_same_currency == 1.0
      assert result.amount_present_in_remittance_information_unstructured == 1.0
      assert result.invoice_identifier_present_in_remittance_information_unstructured == 1.0
    end

    test "the account on our own invoice does not tell who paid it, the one on a cost does" do
      account = "PL61109010140000071219812874"
      amount = Money.new!("PLN", "246.00")

      transaction = %Transaction{
        debtor_name: "Acme Corp",
        debtor_account: account,
        creditor_name: "Acme Corp",
        creditor_account: account,
        booking_date: ~D[2025-01-02],
        amount: amount
      }

      sale = %SalesInvoice{
        effective_buyer_display_name_label: "Acme Corp",
        seller_account_number: account,
        issue_date: ~D[2025-01-01],
        effective_amount_due: amount,
        outstanding_amount: amount
      }

      cost = %CostInvoice{
        seller_display_name: "Acme Corp",
        account_number: account,
        due_date: ~D[2025-01-01],
        effective_amount: amount
      }

      similarity =
        &ParametrizedResult.generate_parametrized_result(&1, transaction).bank_account_similarity

      assert similarity.(sale) == 0.0
      assert similarity.(cost) == 1.0
    end
  end
end
