defmodule Firmowid.Invoicing.HistoryReconciliationTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.Test.Support.OpenAIEnrichmentTestHelpers

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.HistoryReconciliation
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.SalesInvoice

  require Ash.Query

  test "links each invoice awaiting it to the payment the model picks, else skips it" do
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

    payment = payment!(organization_id, bank_account, "-250.00", "Zapłata za usługi marzec")
    other = payment!(organization_id, bank_account, "-400.00", "Przelew")

    test_pid = self()

    stub_openai_history_reconciliation(fn prompt ->
      send(test_pid, {:asked, prompt})

      if prompt =~ "FV/PAID/1",
        do: %{"candidate" => 1, "reason" => "Kwota i data pasują."},
        else: %{"candidate" => 0, "reason" => "Nic nie wskazuje na tę fakturę."}
    end)

    assert HistoryReconciliation.reconcile(organization_id, 2) == :more
    assert HistoryReconciliation.reconcile(organization_id, 20) == :done

    assert_received {:asked, first}
    assert_received {:asked, second}
    refute_received {:asked, _prompt}
    assert [paid_prompt] = Enum.filter([first, second], &(&1 =~ "FV/PAID/1"))
    assert paid_prompt =~ "Zapłata za usługi marzec"
    assert Enum.any?([first, second], &(&1 =~ "FV/UNCLEAR/1"))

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

  test "neither links nor offers the model a transfer to another supplier's account" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = InvoiceMatching.matcher_scope(organization_id)
    payment!(organization_id, bank_account_fixture!(admin), "-250.00", "FV 1/2026")

    cost_invoice!(organization_id, "FV 9/2025", "-900.00", ~D[2026-01-02], %{
      seller_nip: "5260250274",
      account_number: "02114020040000300201355387",
      skip_invoicing: true
    })

    invoice =
      cost_invoice!(organization_id, "FV 1/2026", "-250.00", ~D[2026-03-02], %{
        seller_nip: "1234563218"
      })

    # Without a stub, asking the model would fail.
    assert HistoryReconciliation.reconcile(organization_id, 20) == :done
    assert %{skip_invoicing: true, transactions: []} = cost_reload(invoice, scope)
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

  defp sales_invoice!(organization_id, number, issue_date) do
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
      organization_id: organization_id
    })
  end

  defp payment!(organization_id, bank_account, amount, title) do
    unique = System.unique_integer([:positive])

    Ash.Seed.seed!(Transaction, %{
      transaction_id: "TX-HISTORY-#{unique}",
      internal_transaction_id: "INT-TX-HISTORY-#{unique}",
      creditor_name: "Jan Kowalski",
      creditor_account: "PL02114020040000300201355387",
      debtor_name: "Firma Sp. z o.o.",
      debtor_account: "PL61109010140000071219812874",
      amount: Money.new!("PLN", Decimal.new(amount)),
      booking_date: ~D[2026-03-12],
      value_date: ~D[2026-03-12],
      remittance_information_unstructured: title,
      bank_account_id: bank_account.id,
      skip_invoicing: false,
      organization_id: organization_id
    })
  end

  defp cost_reload(invoice, scope), do: Invoicing.get_cost_invoice!(invoice.id, load: [:transactions], scope: scope)
end
