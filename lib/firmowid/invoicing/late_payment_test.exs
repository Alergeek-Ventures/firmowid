defmodule Firmowid.Invoicing.LatePaymentTest do
  # The pinned clock is global.
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.LatePayment
  alias Firmowid.Scope

  describe "interest/4" do
    test "counts each day after the last day to pay at the rate of its half-year" do
      assert {:ok, %{amount: amount, periods: [period]}} =
               LatePayment.interest(Money.new(:PLN, 6150), ~D[2026-11-30], ~D[2026-12-26])

      # 6150 * 13.75% * 26 / 365
      assert Money.equal?(amount, Money.new(:PLN, "60.24"))

      assert %{from: ~D[2026-12-01], to: ~D[2026-12-26], days: 26, source: "M.P. 2026 poz. 642"} =
               period

      # 10000 * (14% * 10 + 13.75% * 5) / 365, rounded once
      assert {:ok, %{amount: amount, periods: [%{days: 10}, %{days: 5}]}} =
               LatePayment.interest(Money.new(:PLN, 10_000), ~D[2026-06-20], ~D[2026-07-05])

      assert Money.equal?(amount, Money.new(:PLN, "57.19"))
    end

    test "a public medical entity pays the lower rate" do
      assert {:ok, %{periods: [%{annual_rate_percent: rate}]}} =
               LatePayment.interest(Money.new(:PLN, 100), ~D[2026-11-30], ~D[2026-12-26], public_medical_entity?: true)

      assert Decimal.equal?(rate, "11.75")
    end

    test "is refused when the rate of a single day is unknown" do
      amount = Money.new(:PLN, 100)

      assert {:ok, _interest} = LatePayment.interest(amount, ~D[2023-12-31], ~D[2024-01-01])

      assert {:error, :rate_unknown} =
               LatePayment.interest(amount, ~D[2023-12-30], ~D[2024-01-01])

      assert {:error, :rate_unknown} =
               LatePayment.interest(amount, ~D[2026-12-01], ~D[2099-01-01])
    end
  end

  test "a term that ends on a day off moves to the next working day" do
    # A Saturday, and Christmas Eve followed by two holidays and a Sunday.
    assert LatePayment.last_day_to_pay(~D[2026-11-28]) == ~D[2026-11-30]
    assert LatePayment.last_day_to_pay(~D[2026-12-24]) == ~D[2026-12-28]
  end

  test "the compensation grows with the amount owed" do
    for {amount, euro} <- [{"5000", 40}, {"5000.01", 70}, {"49999.99", 70}, {"50000", 100}] do
      assert LatePayment.compensation_eur(Money.new(:PLN, amount)) == euro
    end

    # The first day of the delay is in December, so the rate is the last one of November.
    assert LatePayment.compensation_rate_day(~D[2026-11-30]) == ~D[2026-11-30]
    assert LatePayment.compensation_rate_day(~D[2026-11-27]) == ~D[2026-10-31]
  end

  describe "calculate_late_payment_interest" do
    setup do
      Application.put_env(:firmowid, :now, ~U[2026-12-26 11:00:00Z])
      on_exit(fn -> Application.delete_env(:firmowid, :now) end)

      admin = admin_fixture()
      %{admin: admin, scope: Scope.new!(admin, admin.member.organization_id)}
    end

    test "computes what is overdue and unpaid and says why it leaves out the rest", %{
      admin: admin,
      scope: scope
    } do
      account = bank_account_fixture!(admin, %{name: "Main account", gocardless_id: "account"})
      # Added by hand, it never synchronizes, which says nothing about the bank data.
      bank_account_fixture!(admin, %{name: "Typed in"})

      late = invoice!(scope, %{})
      paid = invoice!(scope, %{})

      private =
        invoice!(scope, %{buyer_type: :individual, buyer_id: nil, buyer_full_name: "Jan Kowalski"})

      foreign = invoice!(scope, %{buyer_country: "DE"})
      in_euro = invoice!(scope, %{currency: "EUR"})
      ancient = invoice!(scope, %{due_date: ~D[2023-10-02]})
      # The term ends on a day off, so today is still in time.
      on_time = invoice!(scope, %{due_date: ~D[2026-12-25]})

      pay!(paid, 6150, ~D[2026-12-01], account, scope)

      result = calculate!(scope, [late, paid, private, foreign, in_euro, ancient, on_time])

      assert %{
               calculated_on: ~D[2026-12-26],
               bank_accounts: [%{name: "Main account", last_synced_at: nil}]
             } = result

      assert [claim] = result.invoices
      assert %{days_late: 26, compensation_eur: 70, last_day_to_pay: ~D[2026-11-30]} = claim
      assert claim.invoice_id == late.id
      assert Money.equal?(claim.interest, Money.new(:PLN, "60.24"))
      # The stub's euro rate is 4.
      assert Money.equal?(claim.compensation, Money.new(:PLN, 280))
      assert Money.equal?(result.total_interest, claim.interest)

      assert Map.new(result.not_calculated, &{&1.invoice_id, &1.reason}) == %{
               paid.id => :nothing_overdue,
               on_time.id => :nothing_overdue,
               private.id => :private_buyer,
               foreign.id => :foreign_buyer,
               in_euro.id => :foreign_currency,
               ancient.id => :rate_unknown
             }
    end

    test "each part paid late bears interest until its day, and the rest until today", %{
      admin: admin,
      scope: scope
    } do
      account = bank_account_fixture!(admin)
      invoice = invoice!(scope, %{})
      pay!(invoice, 1500, ~D[2026-12-21], account, scope)
      pay!(invoice, 2000, ~D[2026-12-10], account, scope)

      # Whoever may ask sees the payments too.
      reader =
        scope.tenant |> user_in_org_fixture(%{role: :invoicing}) |> Scope.new!(scope.tenant)

      assert %{invoices: [claim], not_calculated: []} = result = calculate!(reader, [invoice])

      assert [
               %{paid_on: ~D[2026-12-10], days_late: 10} = first,
               %{paid_on: ~D[2026-12-21], days_late: 21} = second
             ] = claim.late_payments

      # 2000 * 13.75% * 10 / 365, 1500 * 13.75% * 21 / 365 and 2650 * 13.75% * 26 / 365
      assert Money.equal?(first.interest, Money.new(:PLN, "7.53"))
      assert Money.equal?(second.interest, Money.new(:PLN, "11.87"))
      assert Money.equal?(claim.interest_on_amount_due, Money.new(:PLN, "25.96"))
      assert Money.equal?(claim.interest, Money.new(:PLN, "45.36"))

      assert Money.equal?(claim.amount_due, Money.new(:PLN, 2650))
      assert Money.equal?(result.total_amount_due, Money.new(:PLN, 2650))
      assert Money.equal?(result.total_interest, Money.new(:PLN, "45.36"))
      # All 6150 was late, whatever came since.
      assert claim.compensation_eur == 70
    end

    test "a part paid in time bears no interest and does not raise the compensation", %{
      admin: admin,
      scope: scope
    } do
      invoice = invoice!(scope, %{})
      pay!(invoice, 1150, ~D[2026-11-30], bank_account_fixture!(admin), scope)

      assert %{invoices: [claim]} = calculate!(scope, [invoice])
      assert %{late_payments: [], compensation_eur: 40} = claim
      assert Money.equal?(claim.amount_due, Money.new(:PLN, 5000))
      # 5000 * 13.75% * 26 / 365
      assert Money.equal?(claim.interest, Money.new(:PLN, "48.97"))
    end

    test "a part the bank books on a later day bears interest until today", %{
      admin: admin,
      scope: scope
    } do
      invoice = invoice!(scope, %{})
      # No rate is known for that day.
      pay!(invoice, 1150, ~D[2099-01-02], bank_account_fixture!(admin), scope)

      assert %{invoices: [%{late_payments: [%{days_late: 26}]} = claim]} =
               calculate!(scope, [invoice])

      # 1150 * 13.75% * 26 / 365 = 11.26 and the 48.97 of the rest
      assert Money.equal?(claim.interest, Money.new(:PLN, "60.23"))
    end

    test "a correction to PLN of an invoice in euro is computed once nothing was paid in euro", %{
      admin: admin,
      scope: scope
    } do
      account = bank_account_fixture!(admin, %{currency: "EUR"})

      [paid_nothing, paid_in_part] =
        invoices = for _ <- 1..2, do: invoice!(scope, %{currency: "EUR"})

      # A second payment of a paid invoice pays nothing of it, also after the first one is unlinked.
      first = pay!(paid_nothing, Money.new(:EUR, 6150), ~D[2026-12-10], account, scope)
      pay!(paid_nothing, Money.new(:EUR, 6150), ~D[2026-12-11], account, scope)
      Invoicing.disconnect_sales_invoice_transactions!(paid_nothing, [first.id], scope: scope)
      pay!(paid_in_part, Money.new(:EUR, 1150), ~D[2026-12-10], account, scope)

      for invoice <- invoices,
          do: invoice!(scope, %{ksef_invoice_kind: :kor, corrected_invoice_id: invoice.id})

      assert %{invoices: [claim], not_calculated: [refused]} = calculate!(scope, invoices)
      assert %{late_payments: []} = claim
      assert claim.invoice_id == paid_nothing.id
      assert Money.equal?(claim.amount_due, Money.new(:PLN, 6150))
      assert Money.equal?(claim.interest, Money.new(:PLN, "60.24"))
      assert refused == %{invoice_id: paid_in_part.id, reason: :foreign_currency}
    end

    test "corrections change the buyer, and a term they leave unclear is refused", %{scope: scope} do
      correct! = fn invoice, attrs ->
        # A correction imported without a term keeps its issue date as one.
        %{
          ksef_invoice_kind: :kor,
          corrected_invoice_id: invoice.id,
          issue_date: ~D[2026-12-15],
          due_date: ~D[2026-12-15]
        }
        |> Map.merge(attrs)
        |> then(&invoice!(scope, &1))

        invoice
      end

      no_country = invoice!(scope, %{buyer_country: nil})
      corrected = scope |> invoice!(%{}) |> correct!.(%{})

      no_term =
        scope |> invoice!(%{due_date: ~D[2026-11-16]}) |> correct!.(%{due_date: ~D[2026-11-16]})

      extended =
        scope |> invoice!(%{}) |> correct!.(%{due_date: ~D[2026-12-21]}) |> correct!.(%{})

      moved_abroad = scope |> invoice!(%{}) |> correct!.(%{buyer_country: "DE"})

      result = calculate!(scope, [no_country, corrected, no_term, extended, moved_abroad])

      assert Enum.all?(result.invoices, &match?(%{due_date: ~D[2026-11-30], days_late: 26}, &1))

      assert Enum.sort(Enum.map(result.invoices, & &1.invoice_id)) ==
               Enum.sort([no_country.id, corrected.id])

      assert Map.new(result.not_calculated, &{&1.invoice_id, &1.reason}) == %{
               no_term.id => :payment_term_unclear,
               extended.id => :payment_term_unclear,
               moved_abroad.id => :foreign_buyer
             }
    end

    test "only the company's members who see payments may ask", %{scope: scope} do
      late = invoice!(scope, %{})

      reader =
        scope.tenant |> user_in_org_fixture(%{role: :invoicing}) |> Scope.new!(scope.tenant)

      assert %{invoices: [_claim]} = calculate!(reader, [late])

      for role <- [:sales_invoicing, :employee] do
        member = scope.tenant |> user_in_org_fixture(%{role: role}) |> Scope.new!(scope.tenant)
        assert {:error, %Ash.Error.Forbidden{}} = calculate(member, [late])
      end

      stranger = admin_fixture()
      other = Scope.new!(stranger, stranger.member.organization_id)

      assert %{invoices: [], not_calculated: [%{reason: :nothing_overdue}]} =
               calculate!(other, [late])
    end
  end

  defp calculate!(scope, invoices) do
    {:ok, result} = calculate(scope, invoices)
    result
  end

  defp calculate(scope, invoices),
    do: Invoicing.calculate_late_payment_interest(Enum.map(invoices, & &1.id), scope: scope)

  defp pay!(invoice, %Money{} = amount, booked_on, account, scope) do
    transaction =
      Ash.Seed.seed!(Transaction, %{
        bank_account_id: account.id,
        organization_id: scope.tenant,
        amount: amount,
        booking_date: booked_on,
        value_date: booked_on
      })

    Invoicing.connect_sales_invoice_transactions!(invoice, [transaction.id], scope: scope)
    transaction
  end

  defp pay!(invoice, amount, booked_on, account, scope),
    do: pay!(invoice, Money.new(:PLN, amount), booked_on, account, scope)

  defp invoice!(scope, attrs) do
    %{
      invoice_number: "FV/#{System.unique_integer([:positive])}",
      sale_date: ~D[2026-11-16],
      issue_date: ~D[2026-11-16],
      due_date: ~D[2026-11-30],
      payment_method: :transfer,
      currency: "PLN",
      seller_nip: "1234567890",
      seller_display_name: "Seller Sp. z o.o.",
      seller_address: "ul. Testowa 1, 00-001 Warszawa",
      buyer_type: :company,
      buyer_id: "5261040828",
      buyer_full_name: "Acme Sp. z o.o.",
      buyer_address: "ul. Polna 1, 00-001 Warszawa",
      buyer_country: "PL",
      ksef_invoice_kind: :vat,
      sales_invoice_items: [
        %{
          name: "Consulting",
          quantity: Decimal.new(1),
          unit: "szt.",
          unit_price: Decimal.new(5000)
        }
      ]
    }
    |> Map.merge(attrs)
    |> seed_sales_invoice!(scope: scope)
  end
end
