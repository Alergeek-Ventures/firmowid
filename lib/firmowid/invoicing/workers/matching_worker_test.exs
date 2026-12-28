defmodule Firmowid.Invoicing.Workers.MatchingWorkerTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias AshOban.Signals.Worker
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Workers.HistoryReconciliationWorker
  alias Firmowid.Invoicing.Workers.MatchingWorker
  alias Firmowid.Scope

  setup do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    %{
      admin: admin,
      organization_id: organization_id,
      bank_account_id: bank_account_fixture!(admin).id,
      scope: InvoiceMatching.matcher_scope(organization_id)
    }
  end

  test "a failing cost invoice fails the job only after the sales invoices are matched",
       context do
    # There is no exchange rate for its currency, and an outgoing transfer to compare it with.
    cost_invoice!(context, "KZT")
    payment!(context, "-123.00")
    sale = sales_invoice!(context, "PLN")
    payment = payment!(context)

    assert {:error, %InvoiceMatching.PassError{count: 1}} = match_organization(context)

    assert %{transactions: [%{id: payment_id}]} =
             Ash.load!(sale, :transactions, scope: context.scope)

    assert payment_id == payment.id
  end

  test "the job tells about the failures of both sides", context do
    cost_invoice!(context, "KZT")
    payment!(context, "-123.00")
    sales_invoice!(context, "KZT", "FV 8/2026")
    # Its payment might as well be for the one that fails.
    sale = sales_invoice!(context, "PLN")
    payment!(context)

    assert {:error, %InvoiceMatching.PassError{count: 2, counts: counts, error_kinds: [kind]}} =
             match_organization(context)

    assert counts == %{kind => 2}
    assert %{transactions: []} = Ash.load!(sale, :transactions, scope: context.scope)
  end

  test "a pass that a new invoice or a sync starts is left to the hourly job when it fails",
       context do
    Oban.Testing.with_testing_mode(:manual, fn ->
      CostInvoice.create!(
        %{
          seller: "Dostawca Sp. z o.o.",
          invoice_identifier: "FV 12/2026",
          sale_date: ~D[2026-01-10],
          issue_date: ~D[2026-01-10],
          items_list: [],
          amount: Money.new!("PLN", "-100.00")
        },
        scope: %Scope{actor: context.admin, tenant: context.organization_id}
      )

      assert [%{max_attempts: 1}] =
               all_enqueued(worker: Worker, args: %{signal: "cost_invoice_created"})
    end)
  end

  test "a history reconciliation that fails or is cut off is queued again by the hourly job",
       context do
    cost_invoice!(context, "KZT", %{awaiting_history_reconciliation: true})
    payment!(context, "-123.00")

    Oban.Testing.with_testing_mode(:manual, fn ->
      {:ok, _job} = HistoryReconciliationWorker.enqueue(context.organization_id)

      assert %{discard: 1, failure: 0} = Oban.drain_queue(queue: :invoicing, with_scheduled: true)
      refute_enqueued(worker: HistoryReconciliationWorker)

      assert {:error, %InvoiceMatching.PassError{}} = match_organization(context)

      assert_enqueued(
        worker: HistoryReconciliationWorker,
        args: %{organization_id: context.organization_id}
      )
    end)
  end

  defp match_organization(%{organization_id: organization_id}),
    do: perform_job(MatchingWorker, %{name: "match_organization", organization_id: organization_id})

  defp cost_invoice!(%{organization_id: organization_id}, currency, attrs \\ %{}) do
    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(
        %{
          seller: "Dostawca Sp. z o.o.",
          seller_display_name: "Dostawca",
          invoice_identifier: "FV 12/2026",
          sale_date: ~D[2026-01-10],
          issue_date: ~D[2026-01-10],
          due_date: ~D[2026-01-24],
          amount: Money.new!(currency, "-100.00"),
          organization_id: organization_id
        },
        attrs
      )
    )
  end

  defp sales_invoice!(%{organization_id: organization_id}, currency, number \\ "FV 7/2026") do
    Ash.Seed.seed!(SalesInvoice, %{
      invoice_number: number,
      buyer_full_name: "Acme Sp. z o.o.",
      seller_display_name: "Firma",
      sale_date: ~D[2026-01-10],
      issue_date: ~D[2026-01-10],
      due_date: ~D[2026-01-24],
      payment_method: :transfer,
      currency: currency,
      currency_rate_source: if(currency != "PLN", do: :document),
      buyer_type: :company,
      organization_id: organization_id,
      sales_invoice_items: [
        %{
          index: 0,
          name: "Usługa",
          quantity: Decimal.new(1),
          unit: "szt.",
          unit_price: Decimal.new("100.00"),
          vat_rate: "23",
          organization_id: organization_id
        }
      ]
    })
  end

  defp payment!(%{organization_id: organization_id, bank_account_id: bank_account_id}, amount \\ "123.00") do
    Ash.Seed.seed!(Transaction, %{
      transaction_id: "TX-WORKER#{amount}",
      internal_transaction_id: "INT-TX-WORKER#{amount}",
      debtor_name: "Acme Sp. z o.o.",
      amount: Money.new!("PLN", amount),
      booking_date: ~D[2026-01-12],
      value_date: ~D[2026-01-12],
      remittance_information_unstructured: "FV 7/2026 123 PLN",
      bank_account_id: bank_account_id,
      organization_id: organization_id
    })
  end
end
