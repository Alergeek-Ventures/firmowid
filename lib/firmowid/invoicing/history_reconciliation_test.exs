defmodule Firmowid.Invoicing.HistoryReconciliationTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.HistoryReconciliation
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.ParametrizedResult
  alias Firmowid.Invoicing.SalesInvoice

  test "links each invoice awaiting it to the payment matching is sure of, else skips it" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = InvoiceMatching.matcher_scope(organization_id)
    bank_account = bank_account_fixture!(admin)

    paid = cost_invoice!(organization_id, "FV/PAID/1", "-250.00", ~D[2026-03-02])
    unclear = cost_invoice!(organization_id, "FV/UNCLEAR/1", "-400.00", ~D[2026-03-02])
    before_bank = cost_invoice!(organization_id, "FV/BEFORE/1", "-100.00", ~D[2026-02-02])

    correction =
      cost_invoice!(organization_id, "FV/BEFORE/1/K", "-10.00", ~D[2026-02-20], %{
        invoice_type: :kor,
        original_invoice_ksef_number: before_bank.ksef_number
      })

    # The company skipped it while it awaited reconciliation.
    skipped =
      cost_invoice!(organization_id, "FV/SKIPPED/1", "-400.00", ~D[2026-03-02], %{
        skip_invoicing: true
      })

    recent =
      cost_invoice!(organization_id, "FV/RECENT/1", "-250.00", ~D[2026-03-02], %{
        awaiting_history_reconciliation: false
      })

    sales = sales_invoice!(organization_id, "FV/SALES/1", ~D[2026-03-02])

    payment = payment!(organization_id, bank_account, "-250.00", "FV/PAID/1 250 PLN")
    # The amount and the dates fit, which alone is not sure enough. Nothing answers for an outside
    # model in this test, so asking one about this pair would fail.
    other = payment!(organization_id, bank_account, "-400.00", "Zapłata za usługi marzec")

    assert HistoryReconciliation.reconcile(organization_id, 2) == :more
    assert HistoryReconciliation.reconcile(organization_id, 20) == :done

    assert %{skip_invoicing: false, transactions: [%{id: payment_id}]} = cost_reload(paid, scope)
    assert payment_id == payment.id
    assert %{skip_invoicing: true, transactions: []} = cost_reload(unclear, scope)
    assert %{skip_invoicing: true, transactions: []} = cost_reload(before_bank, scope)
    assert %{skip_invoicing: true, transactions: []} = cost_reload(skipped, scope)
    # Not awaiting reconciliation: left to the company and to automatic matching.
    assert %{skip_invoicing: false, transactions: []} = cost_reload(recent, scope)
    assert %{skip_invoicing: true} = Invoicing.get_sales_invoice!(sales.id, scope: scope)
    assert %{cost_invoices: []} = Ash.load!(other, :cost_invoices, scope: scope)

    # Settled with the invoice it corrects, not skipped on its own.
    assert %{skip_invoicing: false} = cost_reload(correction, scope)
    refute HistoryReconciliation.awaiting?(scope)
  end

  test "an invoice that fails stays awaiting while the others are settled" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = InvoiceMatching.matcher_scope(organization_id)
    bank_account = bank_account_fixture!(admin)

    # There is no exchange rate for its currency, which any transfer within its dates asks for.
    payment!(organization_id, bank_account, "-70.00", "Zakupy", ~D[2026-01-10])

    failing =
      cost_invoice!(organization_id, "FV/FAILING/1", "-900.00", ~D[2025-12-01], %{
        amount: Money.new!("KZT", "-900.00")
      })

    paid = cost_invoice!(organization_id, "FV/PAID/1", "-250.00", ~D[2026-03-02])
    unpaid = cost_invoice!(organization_id, "FV/UNPAID/1", "-400.00", ~D[2026-03-03])
    payment = payment!(organization_id, bank_account, "-250.00", "FV/PAID/1 250 PLN")

    assert HistoryReconciliation.reconcile(organization_id, 2) == :more

    # Without a settled invoice in it, a batch does not ask for another one.
    assert {:error, %InvoiceMatching.PassError{count: 1}} =
             HistoryReconciliation.reconcile(organization_id, 1)

    assert {:error, %InvoiceMatching.PassError{count: 1}} =
             HistoryReconciliation.reconcile(organization_id, 2)

    assert %{awaiting_history_reconciliation: true, skip_invoicing: false, transactions: []} =
             cost_reload(failing, scope)

    assert %{awaiting_history_reconciliation: false, transactions: [%{id: payment_id}]} =
             cost_reload(paid, scope)

    assert payment_id == payment.id

    assert %{awaiting_history_reconciliation: false, skip_invoicing: true} =
             cost_reload(unpaid, scope)
  end

  test "an invoice that fails leaves for the hourly pass one whose transfer it might have fitted" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = InvoiceMatching.matcher_scope(organization_id)
    payment!(organization_id, bank_account_fixture!(admin), "-250.00", "FV/PAID/1 250 PLN")

    cost_invoice!(organization_id, "FV/FAILING/1", "-900.00", ~D[2026-03-01], %{
      amount: Money.new!("KZT", "-900.00")
    })

    paid = cost_invoice!(organization_id, "FV/PAID/1", "-250.00", ~D[2026-03-02])

    assert {:error, %InvoiceMatching.PassError{count: 1}} =
             HistoryReconciliation.reconcile(organization_id, 20)

    assert %{awaiting_history_reconciliation: false, skip_invoicing: false, transactions: []} =
             cost_reload(paid, scope)
  end

  test "does not link a transfer to another supplier's account" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = InvoiceMatching.matcher_scope(organization_id)
    payment!(organization_id, bank_account_fixture!(admin), "-250.00", "FV 1/2026 250 PLN")

    cost_invoice!(organization_id, "FV 9/2025", "-900.00", ~D[2026-01-02], %{
      seller_nip: "5260250274",
      account_number: "02114020040000300201355387",
      skip_invoicing: true
    })

    invoice =
      cost_invoice!(organization_id, "FV 1/2026", "-250.00", ~D[2026-03-02], %{
        seller_nip: "1234563218"
      })

    assert HistoryReconciliation.reconcile(organization_id, 20) == :done
    assert %{skip_invoicing: true, transactions: []} = cost_reload(invoice, scope)
  end

  test "leaves invoices that one payment fits equally well for a person" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = InvoiceMatching.matcher_scope(organization_id)
    payment!(organization_id, bank_account_fixture!(admin), "-250.00", "Zapłata 250 PLN")

    # Due on the day of the payment, to the payee it names.
    invoices =
      for number <- ["FV 1/2026", "FV 2/2026"] do
        cost_invoice!(organization_id, number, "-250.00", ~D[2026-02-26], %{
          seller_display_name: "Jan Kowalski"
        })
      end

    # The second one is settled in another batch.
    assert HistoryReconciliation.reconcile(organization_id, 1) == :more
    assert HistoryReconciliation.reconcile(organization_id, 1) == :done

    for invoice <- invoices do
      assert %{skip_invoicing: false, awaiting_history_reconciliation: false, transactions: []} =
               cost_reload(invoice, scope)
    end
  end

  test "leaves for a person a sale whose only payment may be a refund" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = InvoiceMatching.matcher_scope(organization_id)
    sale = sales_invoice!(organization_id, "FV/SALES/1", ~D[2026-03-02], "1000.00")

    # The buyer owes as much as a seller.
    cost_invoice!(organization_id, "KOR/1", "1230.00", ~D[2026-03-10], %{
      invoice_type: :kor,
      seller: "Nabywca Sp. z o.o.",
      seller_display_name: "Nabywca Sp. z o.o.",
      awaiting_history_reconciliation: false
    })

    payment!(
      organization_id,
      bank_account_fixture!(admin),
      "1230.00",
      "FV/SALES/1",
      ~D[2026-03-12],
      %{debtor_name: "Nabywca Sp. z o.o.", creditor_name: "Firma Sp. z o.o."}
    )

    assert HistoryReconciliation.reconcile(organization_id, 20) == :done

    assert %{skip_invoicing: false, awaiting_history_reconciliation: false, transactions: []} =
             Invoicing.get_sales_invoice!(sale.id, load: [:transactions], scope: scope)
  end

  test "links only what the model is sure of, not a pair that nothing else fits" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = InvoiceMatching.matcher_scope(organization_id)
    days_ago = DateTime.shift(DateTime.utc_now(), day: -2)

    invoice =
      cost_invoice!(organization_id, "FV/FITS/1", "-250.00", ~D[2027-01-10], %{
        inserted_at: days_ago
      })

    payment =
      payment!(
        organization_id,
        bank_account_fixture!(admin),
        "-250.00",
        "Card 1234",
        ~D[2027-01-12],
        %{
          creditor_name: "DOSTAWCA WARSAW",
          inserted_at: days_ago
        }
      )

    judge = fn -> InvoiceMatching.judge_pair(CostInvoice, invoice.id, payment.id, scope) end

    # The hourly pass links such a pair, but not while the history is being settled.
    recent = Ash.Seed.update!(invoice, %{awaiting_history_reconciliation: false})
    assert judge.() == :certain
    awaiting = cost_invoice!(organization_id, "FV/OLD/1", "-900.00", ~D[2026-01-02])
    assert judge.() == {:uncertain, :score}
    assert InvoiceMatching.match_cost_invoices(scope) == :ok
    assert %{transactions: []} = cost_reload(invoice, scope)

    Ash.Seed.update!(recent, %{awaiting_history_reconciliation: true})
    assert HistoryReconciliation.reconcile(organization_id, 20) == :done

    for settled <- [invoice, awaiting],
        do: assert(%{skip_invoicing: true, transactions: []} = cost_reload(settled, scope))
  end

  test "scores no other pending invoice when none of its own has a transfer" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    bank_account = bank_account_fixture!(admin)

    # From long before the bank history, beside current invoices with transfers of their own.
    old = cost_invoice!(organization_id, "FV/OLD/1", "-250.00", ~D[2025-03-02])

    for number <- 1..3 do
      cost_invoice!(organization_id, "FV/NEW/#{number}", "-250.00", ~D[2026-03-02], %{
        awaiting_history_reconciliation: false
      })

      payment!(organization_id, bank_account, "-250.00", "FV/NEW/#{number}")
    end

    # Calls are counted only in a loaded module, which nothing before this may have loaded.
    Code.ensure_loaded!(ParametrizedResult)
    scoring = {ParametrizedResult, :generate_parametrized_result, 2}
    assert :erlang.trace_pattern(scoring, true, [:call_count]) == 1
    on_exit(fn -> :erlang.trace_pattern(scoring, false, [:call_count]) end)

    assert HistoryReconciliation.reconcile(organization_id, 20) == :done
    assert :erlang.trace_info(scoring, :call_count) == {:call_count, 0}

    scope = InvoiceMatching.matcher_scope(organization_id)
    assert %{skip_invoicing: true, transactions: []} = cost_reload(old, scope)
  end

  test "asks for no rate of an invoice paid through its correction" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = InvoiceMatching.matcher_scope(organization_id)
    bank_account = bank_account_fixture!(admin)
    payment = payment!(organization_id, bank_account, "-250.00", "FV/PAID/1 250 PLN")
    paid = cost_invoice!(organization_id, "FV/PAID/1", "-250.00", ~D[2026-03-02])

    # In a currency that has no rate in tests, so converting its amount would raise.
    foreign = %{amount: Money.new!("BGN", "-100.00"), awaiting_history_reconciliation: false}

    # Linked before the invoice it corrects reached Firmowid: later the link is refused.
    correction =
      cost_invoice!(
        organization_id,
        "FV/BGN/1/K",
        "0",
        ~D[2026-03-02],
        Map.merge(foreign, %{invoice_type: :kor, original_invoice_ksef_number: "KSEF-FV/BGN/1"})
      )

    settling = payment!(organization_id, bank_account, "-10.00", "FV/BGN/1/K")

    {:ok, _invoices} =
      Invoicing.connect_transaction_to_invoices(settling.id, [{:cost, correction.id}], scope, %{
        confidence_score: 1.0,
        source: :auto_match
      })

    cost_invoice!(organization_id, "FV/BGN/1", "0", ~D[2026-03-02], foreign)

    assert HistoryReconciliation.reconcile(organization_id, 20) == :done
    assert %{transactions: [%{id: payment_id}]} = cost_reload(paid, scope)
    assert payment_id == payment.id
  end

  test "keeps apart a cost and a sales invoice with one id" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = InvoiceMatching.matcher_scope(organization_id)

    payment =
      payment!(organization_id, bank_account_fixture!(admin), "-250.00", "FV/PAID/1 250 PLN")

    # The older one is settled first.
    sales = sales_invoice!(organization_id, "FV/SALES/1", ~D[2026-03-01])
    cost = cost_invoice!(organization_id, "FV/PAID/1", "-250.00", ~D[2026-03-02], %{id: sales.id})

    assert HistoryReconciliation.reconcile(organization_id, 20) == :done

    assert %{skip_invoicing: true, transactions: []} =
             Invoicing.get_sales_invoice!(sales.id, load: [:transactions], scope: scope)

    assert %{skip_invoicing: false, transactions: [%{id: payment_id}]} = cost_reload(cost, scope)
    assert payment_id == payment.id
  end

  defp cost_invoice!(organization_id, number, amount, issue_date, attrs \\ %{}) do
    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(
        %{
          awaiting_history_reconciliation: true,
          seller: "Dostawca Sp. z o.o.",
          seller_display_name: "Dostawca",
          invoice_identifier: number,
          ksef_number: "KSEF-" <> number,
          sale_date: issue_date,
          issue_date: issue_date,
          due_date: Date.add(issue_date, 14),
          amount: Money.new!("PLN", Decimal.new(amount)),
          skip_invoicing: false,
          organization_id: organization_id
        },
        attrs
      )
    )
  end

  defp sales_invoice!(organization_id, number, issue_date, net \\ nil) do
    Ash.Seed.seed!(SalesInvoice, %{
      awaiting_history_reconciliation: true,
      invoice_number: number,
      ksef_number: "KSEF-" <> number,
      buyer_full_name: "Nabywca Sp. z o.o.",
      seller_display_name: "Firma",
      sale_date: issue_date,
      issue_date: issue_date,
      due_date: Date.add(issue_date, 14),
      payment_method: :transfer,
      currency: "PLN",
      buyer_type: :company,
      organization_id: organization_id,
      sales_invoice_items: items(organization_id, net)
    })
  end

  defp items(_organization_id, nil), do: []

  defp items(organization_id, net) do
    [
      %{
        index: 0,
        name: "Usługa",
        quantity: Decimal.new(1),
        unit: "szt.",
        unit_price: Decimal.new(net),
        vat_rate: "23",
        organization_id: organization_id
      }
    ]
  end

  defp payment!(organization_id, bank_account, amount, title, date \\ ~D[2026-03-12], attrs \\ %{}) do
    unique = System.unique_integer([:positive])

    defaults = %{
      transaction_id: "TX-HISTORY-#{unique}",
      internal_transaction_id: "INT-TX-HISTORY-#{unique}",
      creditor_name: "Jan Kowalski",
      creditor_account: "PL02114020040000300201355387",
      debtor_name: "Firma Sp. z o.o.",
      debtor_account: "PL61109010140000071219812874",
      amount: Money.new!("PLN", Decimal.new(amount)),
      booking_date: date,
      value_date: date,
      remittance_information_unstructured: title,
      bank_account_id: bank_account.id,
      skip_invoicing: false,
      organization_id: organization_id
    }

    Ash.Seed.seed!(Transaction, Map.merge(defaults, attrs))
  end

  defp cost_reload(invoice, scope), do: Invoicing.get_cost_invoice!(invoice.id, load: [:transactions], scope: scope)
end
