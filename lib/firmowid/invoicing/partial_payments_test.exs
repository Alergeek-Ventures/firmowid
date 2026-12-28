defmodule Firmowid.Invoicing.PartialPaymentsTest do
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures, only: [seed_sales_invoice!: 2]

  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.HistoryReconciliation
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  setup do
    admin = admin_fixture()

    %{
      scope: %Scope{actor: admin, tenant: admin.member.organization_id},
      account: bank_account_fixture!(admin)
    }
  end

  describe "an invoice paid in parts" do
    test "waits for the rest and is paid once it comes", context do
      invoice = invoice!("1000.00", context)
      first = transfer!("1000.00", context)

      connect!(invoice, first, context)
      assert state(invoice, context) == {:pending, pln("230.00")}
      assert waits_for_payment?(invoice, context)

      connect!(invoice, transfer!("230.00", context), context)
      assert state(invoice, context) == {:matched, pln("0.00")}
      refute waits_for_payment?(invoice, context)

      Invoicing.disconnect_sales_invoice_transactions!(invoice, [first.id], scope: context.scope)
      assert state(invoice, context) == {:pending, pln("1000.00")}
    end

    test "waits for the rest again when a correction raises it", context do
      invoice = invoice!("1000.00", context)
      connect!(invoice, transfer!("1230.00", context), context)

      invoice!("1100.00", context, %{
        ksef_invoice_kind: :kor,
        corrected_invoice_id: invoice.id,
        ksef_number: "1234563218-20270107-62EAFD400000-C1"
      })

      assert state(invoice, context) == {:pending, pln("123.00")}
    end

    test "stays paid when it was linked before amounts were kept", context do
      invoice = invoice!("1000.00", context)
      transfer = transfer!("500.00", context)

      Ash.Seed.seed!(SalesInvoiceTransaction, %{
        sales_invoice_id: invoice.id,
        transaction_id: transfer.id,
        organization_id: context.scope.tenant
      })

      assert state(invoice, context) == {:matched, pln("0.00")}
      assert left(transfer, context) == pln("0.00")

      # The part the first link paid is not known, so neither is that of the next one.
      connect!(invoice, transfer!("100.00", context), context)
      assert state(invoice, context) == {:matched, pln("0.00")}
    end

    test "keeps waiting for the rest after its history is settled", context do
      invoice = invoice!("1000.00", context, %{awaiting_history_reconciliation: true})
      connect!(invoice, transfer!("1000.00", context), context)

      assert HistoryReconciliation.reconcile(context.scope.tenant, 20) == :done
      assert state(invoice, context) == {:pending, pln("230.00")}
      refute HistoryReconciliation.awaiting?(context.scope)
    end

    test "is closed when its history is settled by a transfer that pays exactly the rest",
         context do
      invoice = invoice!("1000.00", context, %{awaiting_history_reconciliation: true})
      connect!(invoice, transfer!("1000.00", context), context)

      rest =
        transfer!("230.00", context, %{
          remittance_information_unstructured: "Dopłata #{invoice.invoice_number}"
        })

      assert HistoryReconciliation.reconcile(context.scope.tenant, 20) == :done
      assert state(invoice, context) == {:matched, pln("0.00")}
      assert left(rest, context) == pln("0.00")
    end

    test "is settled whole by a transfer in another currency", context do
      invoice = invoice!("1000.00", context)
      transfer = transfer!("100.00", context, %{amount: Money.new!(:EUR, "100.00")})

      connect!(invoice, transfer, context)
      assert state(invoice, context) == {:matched, pln("0.00")}
    end
  end

  describe "automatic matching" do
    test "settles the whole invoice, so that a small difference leaves no rest", context do
      invoice = invoice!("1000.00", context)
      transfer = transfer!("1229.00", context)

      {:ok, _invoices} =
        Invoicing.connect_transaction_to_invoices(
          transfer.id,
          [{:sales, invoice.id}],
          context.scope,
          %{confidence_score: 0.99, source: :auto_match}
        )

      assert state(invoice, context) == {:matched, pln("0.00")}
    end

    test "leaves more than a small difference to pay, or on the transfer", context do
      # At most 1% of the amount due, and no more than 20.00.
      for {net, amount, status, to_pay, on_transfer} <- [
            {"1000.00", "1217.70", :matched, "0.00", "0.00"},
            {"1000.00", "1217.69", :pending, "12.31", "0.00"},
            {"1000.00", "1242.30", :matched, "0.00", "0.00"},
            {"1000.00", "1242.31", :matched, "0.00", "12.31"},
            {"10000.00", "12280.00", :matched, "0.00", "0.00"},
            {"10000.00", "12279.99", :pending, "20.01", "0.00"}
          ] do
        invoice = invoice!(net, context)
        transfer = transfer!(amount, context)

        {:ok, _invoices} =
          Invoicing.connect_transaction_to_invoices(
            transfer.id,
            [{:sales, invoice.id}],
            context.scope,
            %{confidence_score: 0.99, source: :auto_match}
          )

        assert {amount, state(invoice, context), left(transfer, context)} ==
                 {amount, {status, pln(to_pay)}, pln(on_transfer)}
      end
    end

    test "leaves the missing part of a payment that names the invoice to pay", context do
      invoice = invoice!("1000.00", context)
      transfer = naming!(invoice, "1110.00", context)

      match!(context)
      assert linked?(invoice, transfer, context)
      assert state(invoice, context) == {:pending, pln("120.00")}
    end

    test "leaves an overpayment on the transfer", context do
      invoice = invoice!("1000.00", context)
      transfer = naming!(invoice, "1340.00", context)

      match!(context)
      assert state(invoice, context) == {:matched, pln("0.00")}
      assert left(transfer, context) == pln("110.00")
    end

    test "asks for the difference when a correction raises an invoice paid exactly", context do
      invoice = invoice!("1000.00", context)
      naming!(invoice, "1230.00", context)

      match!(context)
      assert state(invoice, context) == {:matched, pln("0.00")}

      invoice!("1100.00", context, %{
        ksef_invoice_kind: :kor,
        corrected_invoice_id: invoice.id,
        ksef_number: "1234563218-20270107-62EAFD400000-C1"
      })

      assert state(invoice, context) == {:pending, pln("123.00")}
    end

    test "pays only its part when it closed the rest and the first payment is unlinked",
         context do
      invoice = invoice!("1000.00", context)
      first = transfer!("1000.00", context)
      connect!(invoice, first, context)
      naming!(invoice, "230.00", context)

      match!(context)
      assert state(invoice, context) == {:matched, pln("0.00")}

      Invoicing.disconnect_sales_invoice_transactions!(invoice, [first.id], scope: context.scope)
      assert state(invoice, context) == {:pending, pln("1000.00")}
    end

    test "settles an invoice from an imported history whole, whatever is missing", context do
      invoice = invoice!("1000.00", context, %{awaiting_history_reconciliation: true})
      transfer = naming!(invoice, "1110.00", context)

      assert HistoryReconciliation.reconcile(context.scope.tenant, 20) == :done
      assert linked?(invoice, transfer, context)
      assert state(invoice, context) == {:matched, pln("0.00")}
    end

    test "leaves out a transfer that was given back whole", context do
      paid = invoice!("1000.00", context)
      connect!(paid, transfer!("1230.00", context), context)
      next = invoice!("1000.00", context)

      # A second payment of the first invoice, given back and then unlinked.
      second = naming!(next, "1230.00", context)
      connect!(paid, second, context)

      Finances.connect_transaction_refund!(refund!("-1230.00", context), second.id, scope: context.scope)

      Invoicing.disconnect_sales_invoice_transactions!(paid, [second.id], scope: context.scope)

      match!(context)
      refute linked?(next, second, context)

      # Given back after the pass had read it.
      next = Ash.load!(next, :outstanding_amount, scope: context.scope)

      assert InvoiceMatching.link_unsettled(
               second,
               [next],
               %{confidence_score: 0.99, source: :auto_match},
               InvoiceMatching.matcher_scope(context.scope.tenant)
             ) == {:ok, :settled}
    end

    test "closes the rest only with a transfer that names the invoice and pays exactly the rest",
         context do
      invoice = invoice!("1000.00", context)

      first =
        transfer!("1000.00", context, %{
          remittance_information_unstructured: invoice.invoice_number
        })

      connect!(invoice, first, context)

      [close, unnamed] = [
        transfer!("229.00", context, %{
          remittance_information_unstructured: invoice.invoice_number
        }),
        transfer!("230.00", context)
      ]

      match!(context)
      assert state(invoice, context) == {:pending, pln("230.00")}

      # Both stay proposed; the transfer that already pays the invoice does not come back.
      proposed =
        context.scope
        |> InvoiceMatching.list_pending_transactions()
        |> InvoiceMatching.recommendations(context.scope, 0.0)

      assert [{%{id: id}, %{id: transfer_id}, _score}] = proposed
      assert id == invoice.id and transfer_id in [close.id, unnamed.id]

      Ash.Seed.update!(unnamed, %{
        remittance_information_unstructured: "Dopłata #{invoice.invoice_number}"
      })

      match!(context)
      assert state(invoice, context) == {:matched, pln("0.00")}
    end

    test "never links a pair a person undid, nor the rest of an overpayment", context do
      invoice = invoice!("1000.00", context)

      transfer =
        transfer!("1230.00", context, %{
          remittance_information_unstructured: invoice.invoice_number
        })

      connect!(invoice, transfer, context)

      Invoicing.disconnect_sales_invoice_transactions!(invoice, [transfer.id], scope: context.scope)

      match!(context)
      assert state(invoice, context) == {:pending, pln("1230.00")}

      overpaid = transfer!("2460.00", context)
      connect!(invoice, overpaid, context)
      next = invoice!("1000.00", context)
      Ash.Seed.update!(overpaid, %{remittance_information_unstructured: next.invoice_number})

      match!(context)
      assert state(next, context) == {:pending, pln("1230.00")}
    end
  end

  describe "one transfer for several invoices" do
    test "is split by the stated amounts, all or none", context do
      first = invoice!("1000.00", context)
      second = invoice!("2000.00", context)
      transfer = transfer!("3000.00", context)

      too_much = [{:sales, first.id, pln("1230.00")}, {:sales, second.id, pln("1770.01")}]

      assert {:error, _error} =
               Invoicing.connect_transaction_to_invoices(transfer.id, too_much, context.scope)

      assert state(first, context) == {:pending, pln("1230.00")}

      links = [{:sales, first.id, pln("1230.00")}, {:sales, second.id, pln("1770.00")}]

      assert {:ok, _invoices} =
               Invoicing.connect_transaction_to_invoices(transfer.id, links, context.scope)

      assert state(first, context) == {:matched, pln("0.00")}
      assert state(second, context) == {:pending, pln("690.00")}
      assert left(transfer, context) == pln("0.00")

      assert {:error, _nothing_left} =
               Invoicing.connect_sales_invoice_transactions(
                 invoice!("10.00", context),
                 [transfer.id],
                 scope: context.scope
               )
    end

    test "cannot state more than the invoice needs, or a part of another currency", context do
      invoice = invoice!("1000.00", context)

      for {transfer, amount} <- [
            {transfer!("5000.00", context), pln("1230.01")},
            {transfer!("5000.00", context), pln("0.00")},
            {transfer!("5000.00", context), pln("-1.00")},
            {transfer!("5000.00", context), Money.new!(:EUR, "10.00")},
            {transfer!("1.00", context, %{amount: Money.new!(:EUR, "100.00")}), Money.new!(:EUR, "100.00")}
          ] do
        assert {:error, _error} =
                 Invoicing.connect_sales_invoice_transactions(
                   invoice,
                   [transfer.id],
                   %{amount: amount},
                   scope: context.scope
                 )
      end

      assert state(invoice, context) == {:pending, pln("1230.00")}
    end
  end

  describe "an overpayment" do
    test "pays the next invoice of the client", context do
      transfer = transfer!("1500.00", context)
      connect!(invoice!("1000.00", context), transfer, context)
      assert left(transfer, context) == pln("270.00")

      next = invoice!("1000.00", context)
      connect!(next, transfer, context)

      assert left(transfer, context) == pln("0.00")
      assert state(next, context) == {:pending, pln("960.00")}
    end

    test "is offered to the next invoice still waiting, not to a cancelled one", context do
      cancelled =
        invoice!("500.00", context, %{
          ksef_number: "1234563218-20270101-62EAFD400000-A1",
          due_date: LocalDate.today()
        })

      invoice!("0.00", context, %{
        ksef_invoice_kind: :kor,
        corrected_invoice_id: cancelled.id,
        ksef_number: "1234563218-20270102-62EAFD400000-A2"
      })

      next = invoice!("1000.00", context, %{ksef_number: "1234563218-20270103-62EAFD400000-A3"})
      transfer = transfer!("1500.00", context)
      connect!(invoice!("1000.00", context), transfer, context)

      transfer =
        Ash.load!(transfer, [:overpaid?, :unassigned_amount, :sales_invoices], scope: context.scope)

      assert InvoiceMatching.next_invoice_for_overpayment(transfer, context.scope).id == next.id
    end

    test "is the whole transfer when the invoice was paid twice", context do
      invoice = invoice!("1000.00", context)
      connect!(invoice, transfer!("1230.00", context), context)

      second = transfer!("1230.00", context)
      connect!(invoice, second, context)

      assert left(second, context) == pln("1230.00")
      assert state(invoice, context) == {:matched, pln("0.00")}
    end

    test "is given back by the transfer to the one who overpaid", context do
      transfer = transfer!("1500.00", context)
      connect!(invoice!("1000.00", context), transfer, context)

      refund = refund!("-270.00", context)
      stranger = refund!("-270.00", context, %{creditor_name: "Inna Sp. z o.o."})
      too_big = refund!("-270.01", context)

      assert [%{transaction_id: id, overpayment: overpayment}] =
               Finances.suggest_transaction_refunds!(refund.id, scope: context.scope)

      assert {id, overpayment} == {transfer.id, pln("270.00")}
      assert Finances.suggest_transaction_refunds!(stranger.id, scope: context.scope) == []

      assert {:error, _too_big} =
               Finances.connect_transaction_refund(too_big, transfer.id, scope: context.scope)

      connected = Finances.connect_transaction_refund!(refund, transfer.id, scope: context.scope)

      assert Ash.load!(connected, :reconciliation_status, scope: context.scope).reconciliation_status ==
               :matched

      assert left(transfer, context) == pln("0.00")

      assert {:error, _given_back_already} =
               Finances.connect_transaction_refund(stranger, transfer.id, scope: context.scope)

      Finances.disconnect_transaction_refund!(connected, scope: context.scope)
      assert left(transfer, context) == pln("270.00")
    end
  end

  defp connect!(invoice, transfer, %{scope: scope}),
    do: Invoicing.connect_sales_invoice_transactions!(invoice, [transfer.id], scope: scope)

  defp match!(%{scope: scope}),
    do: :ok = scope.tenant |> InvoiceMatching.matcher_scope() |> InvoiceMatching.match_sales_invoices()

  defp linked?(invoice, transfer, %{scope: scope}),
    do: Enum.any?(Ash.load!(invoice, :transactions, scope: scope).transactions, &(&1.id == transfer.id))

  defp state(invoice, %{scope: scope}) do
    invoice =
      Invoicing.get_sales_invoice!(invoice.id,
        load: [:reconciliation_status, :outstanding_amount],
        scope: scope
      )

    {invoice.reconciliation_status, Money.round(invoice.outstanding_amount)}
  end

  defp left(transfer, %{scope: scope}),
    do:
      transfer.id
      |> Finances.get_transaction!(load: [:unassigned_amount], scope: scope)
      |> Map.fetch!(:unassigned_amount)
      |> Money.round()

  defp waits_for_payment?(invoice, %{scope: scope}),
    do:
      Invoicing.list_sales_invoices!(%{ids: [invoice.id], overdue_on: Date.add(LocalDate.today(), 30)}, scope: scope) !=
        []

  defp pln(amount), do: Money.new!(:PLN, amount)

  defp transfer!(amount, %{scope: scope, account: account}, attributes \\ %{}) do
    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          bank_account_id: account.id,
          organization_id: scope.tenant,
          amount: pln(amount),
          booking_date: LocalDate.today(),
          value_date: LocalDate.today(),
          debtor_name: "Acme Sp. z o.o.",
          remittance_information_unstructured: "Zapłata"
        },
        attributes
      )
    )
  end

  defp naming!(invoice, amount, context),
    do: transfer!(amount, context, %{remittance_information_unstructured: "Faktura #{invoice.invoice_number}"})

  defp refund!(amount, context, attributes \\ %{}),
    do: transfer!(amount, context, Map.merge(%{debtor_name: nil, creditor_name: "ACME SP Z O O"}, attributes))

  defp invoice!(net, %{scope: scope}, attributes \\ %{}) do
    seed_sales_invoice!(
      Map.merge(
        %{
          invoice_number: "FV/#{System.unique_integer([:positive])}/2027",
          issue_date: Date.add(LocalDate.today(), -6),
          sale_date: Date.add(LocalDate.today(), -6),
          due_date: Date.add(LocalDate.today(), 8),
          currency: "PLN",
          invoice_type: :poland,
          ksef_invoice_kind: :vat,
          payment_method: :transfer,
          buyer_full_name: "Acme Sp. z o.o.",
          locked_at: DateTime.utc_now(:second),
          sales_invoice_items: [
            %{
              name: "Usługa",
              quantity: Decimal.new(1),
              unit: "szt.",
              unit_price: Decimal.new(net),
              vat_rate: "23"
            }
          ]
        },
        attributes
      ),
      scope: scope
    )
  end
end
