defmodule Firmowid.Invoicing.InvoiceMatchingRaceTest do
  @moduledoc """
  Checks that an automatic link waits for the link a person or another job is making of the same
  invoice or transaction, and then sees it.
  """

  # The races need independent connections; sandboxed async tests can exhaust the pool.
  use Firmowid.DataCase, async: false

  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.Test.Support.LockRace

  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CostInvoiceTransaction
  alias Firmowid.Invoicing.HistoryReconciliation
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.Repo
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  @timeout 10_000
  @match %{confidence_score: 0.9999, source: :auto_match}
  # The table's name alone also occurs in the check of the transaction, before any invoice is locked.
  @link_inserted ["INSERT INTO \"cost_invoices_transactions\""]
  @sale_link_inserted ["INSERT INTO \"sales_invoices_transactions\""]
  @transfer_synced ["INSERT INTO \"transactions\"", "ON CONFLICT"]
  # A change of its links updates the invoice, which locks it.
  @sale_locked ["UPDATE \"sales_invoices\""]
  # Every event of a company waits for one lock, which the change that records it holds to its end.
  @event_locked ["pg_advisory_xact_lock"]

  setup do
    data =
      independently(fn ->
        owner = admin_fixture()
        organization_id = owner.member.organization_id
        bank_account_id = bank_account_fixture_for_organization!(organization_id).id
        matcher = InvoiceMatching.matcher_scope(organization_id)
        # As a pass reads them, before anything is linked.
        judged = &Ash.load!(&1, :outstanding_amount, scope: matcher)
        sale = judged.(sales_invoice!(organization_id, %{}))

        full = %{
          amount: Money.new!("PLN", "123.00"),
          remittance_information_unstructured: "FV 7/2026"
        }

        %{
          owner: owner,
          scope: %Scope{actor: owner, tenant: organization_id},
          matcher: matcher,
          sale: sale,
          correction:
            sales_invoice!(organization_id, %{
              ksef_invoice_kind: :kor,
              corrected_invoice_id: sale.id
            }),
          invoices:
            for(
              number <- 1..2,
              do:
                organization_id
                |> cost_invoice!(number)
                |> Ash.load!(:effective_amount, scope: matcher)
            ),
          transactions: for(_transfer <- 1..2, do: transaction!(organization_id, bank_account_id)),
          unpaid: judged.(unpaid_invoice!(organization_id)),
          incoming:
            for(
              attrs <- [full, %{full | amount: Money.new!("PLN", "50.00")}],
              do: transaction!(organization_id, bank_account_id, attrs)
            )
        }
      end)

    on_exit(fn -> remove(data.owner) end)
    data
  end

  test "waits for a person who links the invoice to another transfer, and leaves it to them",
       data do
    %{invoices: [invoice, _other], transactions: [transaction, chosen]} = data
    person = paused(@link_inserted, fn -> connect!(invoice, chosen, data.scope) end)

    assert automatic_link(person, transaction, [invoice], data.matcher) == {:ok, :settled}
    assert links(data.matcher) == [{invoice.id, chosen.id}]
  end

  test "waits for a person who links the transfer to another invoice, and leaves it to them",
       data do
    %{invoices: [invoice, chosen], transactions: [transaction, _other]} = data
    person = paused(@link_inserted, fn -> connect!(chosen, transaction, data.scope) end)

    assert automatic_link(person, transaction, [invoice], data.matcher) == {:ok, :settled}
    assert links(data.matcher) == [{chosen.id, transaction.id}]
  end

  test "two jobs that found the same pair link it once", data do
    %{invoices: [invoice, _other], transactions: [transaction, _chosen]} = data

    first =
      paused(["\"transactions\"", "FOR UPDATE"], fn ->
        assert {:ok, :linked} =
                 InvoiceMatching.link_unsettled(transaction, [invoice], @match, data.matcher)
      end)

    assert automatic_link(first, transaction, [invoice], data.matcher) == {:ok, :settled}
    assert links(data.matcher) == [{invoice.id, transaction.id}]
  end

  # A correction takes no new payment, but undoing an unlinking brings back a link from before that.
  test "waits for a person who brings back a link of the invoice's correction, and leaves the invoice to them",
       data do
    %{sale: sale, correction: correction, transactions: [transaction, chosen]} = data

    person =
      paused(@sale_link_inserted, fn ->
        {:ok, _invoices} =
          Invoicing.connect_transaction_to_invoices(
            chosen.id,
            [{:sales, correction.id}],
            data.scope
          )
      end)

    assert automatic_link(person, transaction, [sale], data.matcher) == {:ok, :settled}
  end

  test "waits for a person who records a part payment of the invoice, and leaves the rest to them",
       data do
    %{unpaid: invoice, incoming: [transaction, part]} = data
    person = paused(@sale_link_inserted, fn -> pay_part!(invoice, part, data.scope) end)

    assert automatic_link(person, transaction, [invoice], data.matcher) == {:ok, :settled}
    assert sale_links(data.matcher) == [{invoice.id, part.id}]
  end

  test "the history of an invoice a person pays in part meanwhile leaves it pending", data do
    %{unpaid: invoice, incoming: [_transaction, part]} = data
    person = paused(@sale_link_inserted, fn -> pay_part!(invoice, part, data.scope) end)
    history = blocked(fn -> HistoryReconciliation.reconcile(data.scope.tenant, 20) end)

    assert {:ok, _result} = resume(person)
    assert Task.await(history, @timeout) == :done
    assert sale_links(data.matcher) == [{invoice.id, part.id}]

    assert %{skip_invoicing: false, awaiting_history_reconciliation: false} =
             independently(fn ->
               Invoicing.get_sales_invoice!(invoice.id, scope: data.matcher)
             end)
  end

  test "waits for a sync that rewrites the transfer, and leaves the pair to the next pass",
       data do
    %{invoices: [invoice, _other], transactions: [transaction, _chosen]} = data
    sync = paused(@transfer_synced, fn -> sync_amount!(transaction, "-90.00", data) end)

    assert automatic_link(sync, transaction, [invoice], data.matcher) == {:ok, :settled}
    assert links(data.matcher) == []
  end

  test "the history of an invoice whose transfer a sync rewrites meanwhile leaves it pending",
       data do
    %{unpaid: invoice, incoming: [transaction, _part]} = data
    sync = paused(@transfer_synced, fn -> sync_amount!(transaction, "120.00", data) end)
    history = blocked(fn -> HistoryReconciliation.reconcile(data.scope.tenant, 20) end)

    assert {:ok, _result} = resume(sync)
    assert Task.await(history, @timeout) == :done
    assert sale_links(data.matcher) == []

    assert %{skip_invoicing: false, awaiting_history_reconciliation: false} =
             independently(fn ->
               Invoicing.get_sales_invoice!(invoice.id, scope: data.matcher)
             end)
  end

  test "an automatic link and a person who unlinks the same transfer do not block each other",
       data do
    %{invoices: [invoice, _other], sale: sale, transactions: [transaction, _chosen]} = data

    independently(fn ->
      link = %{transaction_id: transaction.id, organization_id: data.scope.tenant}
      Ash.Seed.seed!(CostInvoiceTransaction, Map.put(link, :cost_invoice_id, invoice.id))
      Ash.Seed.seed!(SalesInvoiceTransaction, Map.put(link, :sales_invoice_id, sale.id))
    end)

    person =
      paused(@sale_locked, fn ->
        {:ok, _transaction} =
          Invoicing.disconnect_transaction_from_all_invoices(transaction, data.scope)
      end)

    # Unlinking refuses the pairs.
    assert automatic_link(person, transaction, [invoice, sale], data.matcher) == {:ok, :settled}
    assert links(data.matcher) == []
  end

  test "an automatic link and a person who links another transfer do not block each other",
       data do
    %{invoices: [invoice, _other], sale: sale, transactions: [transaction, chosen]} = data

    person =
      paused(@sale_locked, fn ->
        {:ok, _invoices} =
          Invoicing.connect_transaction_to_invoices(
            chosen.id,
            [{:sales, sale.id}, {:cost, invoice.id}],
            data.scope
          )
      end)

    assert automatic_link(person, transaction, [invoice, sale], data.matcher) == {:ok, :settled}
    assert links(data.matcher) == [{invoice.id, chosen.id}]
  end

  test "a transfer linked while the release waits keeps its part until the next pass", data do
    %{unpaid: invoice, incoming: [first, second]} = data
    independently(fn -> pay_part!(invoice, first, data.scope) end)

    release =
      paused(["\"transactions\"", "FOR UPDATE"], fn ->
        Invoicing.release_sales_invoice_overpaid_amount(invoice, data.matcher)
      end)

    independently(fn ->
      unlink!(invoice, first, data.scope)
      pay_part!(invoice, second, data.scope)
      lower!(invoice)
    end)

    result = resume(release)
    assert sale_parts(data.matcher) == [Money.new!("PLN", "50.00")]
    assert result == {:ok, {:ok, :unchanged}}
  end

  test "the release and a person who unlinks a transfer do not block each other", data do
    %{unpaid: invoice, incoming: [transfer, _other]} = data

    independently(fn ->
      pay_part!(invoice, transfer, data.scope)
      lower!(invoice)
    end)

    person = paused(@event_locked, fn -> unlink!(invoice, transfer, data.scope) end)

    release =
      blocked(fn -> Invoicing.release_sales_invoice_overpaid_amount(invoice, data.matcher) end)

    assert {:ok, _invoice} = resume(person)
    assert Task.await(release, @timeout) == {:ok, :unchanged}
    assert sale_links(data.matcher) == []
  end

  test "an automatic link and a person who unlinks another transfer do not block each other",
       data do
    %{unpaid: invoice, incoming: [transfer, part]} = data

    judged =
      independently(fn ->
        pay_part!(invoice, part, data.scope)
        Ash.load!(invoice, :outstanding_amount, scope: data.matcher)
      end)

    person = paused(@event_locked, fn -> unlink!(invoice, part, data.scope) end)
    assert automatic_link(person, transfer, [judged], data.matcher) == {:ok, :settled}
  end

  test "two people who unlink transfers from the same invoice do not block each other", data do
    %{unpaid: first, incoming: [shared, other], scope: scope} = data

    second =
      independently(fn ->
        second = unpaid_invoice!(first.organization_id, "100.00", %{invoice_number: "FV 8/2026"})
        Enum.each([first, second], &pay_part!(&1, shared, Money.new!("PLN", "10.00"), scope))
        Enum.each([first, second], &pay_part!(&1, other, Money.new!("PLN", "10.00"), scope))
        second
      end)

    # Unlinks from the first invoice, then from the second.
    everywhere =
      paused(@event_locked, fn ->
        Invoicing.disconnect_transaction_from_all_invoices(shared, scope)
      end)

    once = blocked(fn -> unlink!(second, other, scope) end)

    assert {:ok, {:ok, _transaction}} = resume(everywhere)
    Task.await(once, @timeout)
    assert sale_links(data.matcher) == [{first.id, other.id}]
  end

  test "a person who links a transfer and one who unlinks another do not block each other",
       data do
    %{unpaid: invoice, incoming: [transfer, part]} = data
    independently(fn -> pay_part!(invoice, part, data.scope) end)

    unlinking = paused(@event_locked, fn -> unlink!(invoice, part, data.scope) end)

    linking =
      blocked(fn -> pay_part!(invoice, transfer, Money.new!("PLN", "20.00"), data.scope) end)

    assert {:ok, _invoice} = resume(unlinking)
    Task.await(linking, @timeout)
    assert sale_links(data.matcher) == [{invoice.id, transfer.id}]
  end

  # Starts the automatic link while the other side is paused, and returns its result once that ended.
  defp automatic_link(paused, transaction, invoices, matcher) do
    link =
      blocked(fn -> InvoiceMatching.link_unsettled(transaction, invoices, @match, matcher) end)

    assert {:ok, _result} = resume(paused)
    Task.await(link, @timeout)
  end

  # The bank sends the transfer again with another amount.
  defp sync_amount!(transaction, amount, %{scope: %{tenant: organization_id}}) do
    %{id: id} = transaction

    %{id: ^id} =
      transaction
      |> Map.take([
        :internal_transaction_id,
        :transaction_id,
        :creditor_name,
        :debtor_name,
        :booking_date,
        :value_date,
        :remittance_information_unstructured,
        :bank_account_id
      ])
      |> Map.put(:amount, Money.new!("PLN", amount))
      |> Finances.upsert_transaction_from_sync!(
        actor: %SystemActor{org_id: organization_id, role: :bank_sync},
        tenant: organization_id
      )
  end

  defp connect!(invoice, transaction, scope),
    do: Invoicing.connect_cost_invoice_transactions!(invoice, [transaction.id], scope: scope)

  defp pay_part!(invoice, transaction, amount \\ nil, scope) do
    Invoicing.connect_sales_invoice_transactions!(
      invoice,
      [transaction.id],
      %{amount: amount || transaction.amount},
      scope: scope
    )
  end

  defp unlink!(invoice, transaction, scope),
    do: Invoicing.disconnect_sales_invoice_transactions!(invoice, [transaction.id], scope: scope)

  # A correction of the unpaid invoice to 36.90.
  defp lower!(%{id: id, organization_id: organization_id}) do
    unpaid_invoice!(organization_id, "30.00", %{
      invoice_number: "FK 7/2026",
      ksef_invoice_kind: :kor,
      corrected_invoice_id: id
    })
  end

  defp sale_parts(scope), do: independently(fn -> Enum.map(SalesInvoiceTransaction.read!(scope: scope), & &1.amount) end)

  defp sale_links(scope) do
    independently(fn ->
      for link <- SalesInvoiceTransaction.read!(scope: scope),
          do: {link.sales_invoice_id, link.transaction_id}
    end)
  end

  defp links(scope) do
    independently(fn ->
      for link <- CostInvoiceTransaction.read!(scope: scope),
          do: {link.cost_invoice_id, link.transaction_id}
    end)
  end

  defp cost_invoice!(organization_id, number) do
    Ash.Seed.seed!(CostInvoice, %{
      seller: "Acme Sp. z o.o.",
      seller_display_name: "Acme",
      invoice_identifier: "FV #{number}/2026",
      sale_date: ~D[2026-01-10],
      issue_date: ~D[2026-01-10],
      due_date: ~D[2026-01-24],
      amount: Money.new!("PLN", "-100.00"),
      # The time is in whole seconds, and an unchanged one is not written.
      updated_at: ~U[2026-01-10 12:00:00Z],
      organization_id: organization_id
    })
  end

  defp sales_invoice!(organization_id, attrs) do
    Ash.Seed.seed!(
      SalesInvoice,
      Map.merge(
        %{
          invoice_number: "FV S#{System.unique_integer([:positive])}/2026",
          buyer_full_name: "Acme Sp. z o.o.",
          seller_display_name: "Firma",
          sale_date: ~D[2026-01-10],
          issue_date: ~D[2026-01-10],
          due_date: ~D[2026-01-24],
          payment_method: :transfer,
          currency: "PLN",
          buyer_type: :company,
          updated_at: ~U[2026-01-10 12:00:00Z],
          organization_id: organization_id
        },
        attrs
      )
    )
  end

  # One the history of KSeF brought in, for 123.00.
  defp unpaid_invoice!(organization_id, net \\ "100.00", attrs \\ %{}) do
    invoice = %{
      invoice_number: "FV 7/2026",
      awaiting_history_reconciliation: true,
      sales_invoice_items: [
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
    }

    sales_invoice!(organization_id, Map.merge(invoice, attrs))
  end

  defp transaction!(organization_id, bank_account_id, attrs \\ %{}) do
    unique = System.unique_integer([:positive])

    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          transaction_id: "TX-RACE-#{unique}",
          internal_transaction_id: "INT-TX-RACE-#{unique}",
          creditor_name: "Acme Sp. z o.o.",
          debtor_name: "Acme Sp. z o.o.",
          amount: Money.new!("PLN", "-100.00"),
          booking_date: ~D[2026-01-12],
          value_date: ~D[2026-01-12],
          remittance_information_unstructured: "Zapłata za fakturę",
          bank_account_id: bank_account_id,
          organization_id: organization_id
        },
        attrs
      )
    )
  end

  # The races write rows another connection can see, so they are removed after the test.
  defp remove(owner) do
    Sandbox.unboxed_run(Repo, fn ->
      with_log(fn ->
        organization =
          Core.get_organization!(owner.member.organization_id, authorize?: false)

        assert :ok = Core.destroy_organization(organization, actor: with_session_claims(owner))
        assert :ok = Core.destroy_user(owner, actor: with_session_claims(owner))
      end)
    end)
  end
end
