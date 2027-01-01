defmodule Firmowid.Invoicing.PartialPaymentsTest do
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures, only: [seed_sales_invoice!: 2, unlink_transfer!: 2]

  alias Firmowid.Events
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.HistoryReconciliation
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceExpectedTransaction
  alias Firmowid.Invoicing.SalesInvoiceSettlementEntry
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

  test "the database refuses a part below zero", context do
    link = %{
      sales_invoice_id: invoice!("1000.00", context).id,
      transaction_id: transfer!("1230.00", context).id,
      amount: pln("-0.01")
    }

    assert {:error, error} = SalesInvoiceTransaction.create(link, scope: context.scope)
    assert Exception.message(error) =~ "cannot be negative"

    link = SalesInvoiceTransaction.create!(%{link | amount: pln("0.00")}, scope: context.scope)

    assert {:error, error} =
             SalesInvoiceTransaction.set_amount(link, %{amount: pln("-0.01")}, scope: context.scope)

    assert Exception.message(error) =~ "cannot be negative"
  end

  test "the invoice's page lists another part that names it, but not the part already linked",
       context do
    invoice = invoice!("1000.00", context)
    named = %{remittance_information_unstructured: invoice.invoice_number}
    connect!(invoice, transfer!("500.00", context, named), context)
    next = transfer!("300.00", context, named)

    match!(context)
    assert state(invoice, context) == {:pending, pln("730.00")}

    invoice =
      Ash.load!(
        invoice,
        [
          :effective_amount_due,
          :outstanding_amount,
          :effective_buyer_display_name_label,
          :transactions
        ],
        scope: context.scope
      )

    assert [{%{id: listed}, _score}] =
             InvoiceMatching.get_potential_transactions_for_invoice(invoice, context.scope)

    assert listed == next.id
  end

  describe "automatic matching" do
    test "settles the whole invoice, so that a small difference leaves no rest", context do
      for source <- [:auto_match, :only_owed] do
        invoice = invoice!("1000.00", context)
        transfer = transfer!("1229.00", context)

        {:ok, _invoices} =
          Invoicing.connect_transaction_to_invoices(
            transfer.id,
            [{:sales, invoice.id}],
            context.scope,
            %{confidence_score: 0.99, source: source}
          )

        assert state(invoice, context) == {:matched, pln("0.00")}
        assert left(transfer, context) == pln("0.00")
      end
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

  describe "linking a linked transfer again" do
    test "gives a second payment to the invoice once the first one is unlinked", context do
      invoice = invoice!("1000.00", context)
      first = transfer!("1230.00", context)
      second = transfer!("1230.00", context)
      connect!(invoice, first, context)
      connect!(invoice, second, context)

      Invoicing.disconnect_sales_invoice_transactions!(invoice, [first.id], scope: context.scope)
      assert state(invoice, context) == {:pending, pln("1230.00")}
      assert next_invoice(second, context) == invoice.id

      for _again <- 1..2 do
        connect!(invoice, second, context)
        assert state(invoice, context) == {:matched, pln("0.00")}
        assert left(second, context) == pln("0.00")
      end
    end

    test "replaces its part with the stated one, up to what both sides have", context do
      invoice = invoice!("1000.00", context)
      connect!(invoice, transfer!("400.00", context), context)
      transfer = transfer!("900.00", context)

      for {amount, to_pay, on_transfer} <- [
            {"500.00", "330.00", "400.00"},
            {"700.00", "130.00", "200.00"},
            {"700.00", "130.00", "200.00"},
            {"830.00", "0.00", "70.00"},
            {"100.00", "730.00", "800.00"}
          ] do
        assert {:ok, _invoice} = connect_part(invoice, transfer, amount, context)

        assert {amount, state(invoice, context), left(transfer, context)} ==
                 {amount, {if(to_pay == "0.00", do: :matched, else: :pending), pln(to_pay)}, pln(on_transfer)}
      end

      for amount <- ["830.01", "0.00", "-1.00"] do
        assert {:error, _error} = connect_part(invoice, transfer, amount, context)
      end

      assert {:error, _error} =
               connect_part(invoice!("9000.00", context), transfer, "800.01", context)

      assert left(transfer, context) == pln("800.00")
    end

    test "keeps a stated split while the transfer has nothing left", context do
      first = invoice!("1000.00", context)
      second = invoice!("1000.00", context)
      transfer = transfer!("1230.00", context)
      assert {:ok, _invoice} = connect_part(first, transfer, "500.00", context)
      assert {:ok, _invoice} = connect_part(second, transfer, "730.00", context)

      for invoice <- [first, second, first], do: connect!(invoice, transfer, context)

      assert state(first, context) == {:pending, pln("730.00")}
      assert state(second, context) == {:pending, pln("500.00")}
    end

    test "comes before a new transfer of the same call", context do
      invoice = invoice!("1000.00", context)
      new = transfer!("1230.00", context, %{booking_date: Date.add(LocalDate.today(), -3)})
      linked = transfer!("1000.00", context)
      assert {:ok, _invoice} = connect_part(invoice, linked, "100.00", context)

      Invoicing.connect_sales_invoice_transactions!(invoice, [new.id, linked.id], scope: context.scope)

      assert state(invoice, context) == {:matched, pln("0.00")}
      assert left(linked, context) == pln("0.00")
      assert left(new, context) == pln("1000.00")
    end

    test "pays what a correction raised with the overpayment of the same transfer", context do
      invoice = invoice!("1000.00", context)
      transfer = transfer!("1500.00", context)
      connect!(invoice, transfer, context)
      invoice!("1000.00", context, %{due_date: LocalDate.today()})
      correct!(invoice, "1100.00", context)

      assert state(invoice, context) == {:pending, pln("123.00")}
      assert next_invoice(transfer, context) == invoice.id

      connect!(invoice, transfer, context)
      assert state(invoice, context) == {:matched, pln("0.00")}
      assert left(transfer, context) == pln("147.00")
    end

    test "changes nothing when the link settles the whole invoice, and takes no amount",
         context do
      invoice = invoice!("1000.00", context)
      transfer = transfer!("500.00", context)

      link =
        Ash.Seed.seed!(SalesInvoiceTransaction, %{
          sales_invoice_id: invoice.id,
          transaction_id: transfer.id,
          organization_id: context.scope.tenant
        })

      connect!(invoice, transfer, context)
      assert {:error, _error} = connect_part(invoice, transfer, "500.00", context)
      assert Ash.reload!(link, scope: context.scope).amount == nil
      assert state(invoice, context) == {:matched, pln("0.00")}
    end
  end

  describe "linking again a transfer of a document that takes no new payment" do
    test "changes the part it pays of a correction linked before those were refused", context do
      correction = "1000.00" |> invoice!(context) |> correct!("1100.00", context)
      transfer = transfer!("900.00", context)

      Ash.Seed.seed!(SalesInvoiceTransaction, %{
        sales_invoice_id: correction.id,
        transaction_id: transfer.id,
        organization_id: context.scope.tenant,
        amount: pln("500.00")
      })

      assert {:error, _refused} =
               connect_part(correction, transfer!("100.00", context), "100.00", context)

      assert {:ok, _invoice} = connect_part(correction, transfer, "700.00", context)
      assert parts(correction, context) == %{transfer.id => pln("700.00")}
    end

    test "keeps the link of an invoice that was cancelled or paid on issue", context do
      cancelled = invoice!("1000.00", context)
      payment = transfer!("1230.00", context)
      connect!(cancelled, payment, context)
      correct!(cancelled, "0.00", context)

      paid_on_issue = invoice!("1000.00", context, %{paid_on: LocalDate.today()})
      expect_payment!(paid_on_issue, context)
      advance = transfer!("1230.00", context)

      assert {:ok, _linked} =
               Invoicing.connect_transaction_to_invoices(
                 advance.id,
                 [{:sales, paid_on_issue.id}],
                 context.scope
               )

      for {invoice, transfer} <- [{cancelled, payment}, {paid_on_issue, advance}] do
        before = parts(invoice, context)
        connect!(invoice, transfer, context)
        assert parts(invoice, context) == before
      end
    end
  end

  describe "a sale whose payment is not among its transfers" do
    test "takes its payment and its refund after it was cancelled", context do
      invoice = invoice!("1000.00", context)
      correct!(invoice, "0.00", context)

      # Nobody linked the payment before the invoice was cancelled.
      payment = transfer!("1230.00", context)
      refund = transfer!("-1230.00", context)
      connect!(invoice, refund, context)
      connect!(invoice, payment, context)
      assert linked?(invoice, payment, context) and linked?(invoice, refund, context)
    end

    test "takes the refund of a cancelled invoice paid on issue, whether or not its payment came",
         context do
      for paid? <- [true, false] do
        invoice = invoice!("1000.00", context, %{paid_on: LocalDate.today()})
        expected = expect_payment!(invoice, context)
        if paid?, do: fulfil!(expected, context)
        correct!(invoice, "0.00", context)

        refund = transfer!("-1230.00", context)
        connect!(invoice, refund, context)
        assert linked?(invoice, refund, context)
      end
    end

    test "takes what a correction changes once the expected payment came", context do
      for {net, difference} <- [{"500.00", "-615.00"}, {"1100.00", "123.00"}] do
        invoice = invoice!("1000.00", context, %{paid_on: LocalDate.today()})
        invoice |> expect_payment!(context) |> fulfil!(context)
        correct!(invoice, net, context)

        transfer = transfer!(difference, context)
        connect!(invoice, transfer, context)
        assert linked?(invoice, transfer, context)
      end
    end

    test "refuses exactly the payment it expects, whatever else came", context do
      invoice = invoice!("1000.00", context, %{paid_on: LocalDate.today()})
      expect_payment!(invoice, context)
      other = invoice!("500.00", context)

      # What a correction added, a part, a refund, and one transfer for this invoice and another.
      for amount <- ["123.00", "1229.99", "1230.01", "-1230.00"] do
        transfer = transfer!(amount, context)
        refute refused_as_expected?(invoice, transfer, context)
        assert linked?(invoice, transfer, context)

        Invoicing.disconnect_sales_invoice_transactions!(invoice, [transfer.id], scope: context.scope)
      end

      connect!(invoice, transfer!("123.00", context), context)
      assert refused_as_expected?(invoice, transfer!("1230.00", context), context)

      both = transfer!("738.00", context)
      connect!(other, both, context)
      connect!(invoice, both, context)
      assert linked?(invoice, both, context)
    end

    test "refuses the payment it expects when other transfers add up to it", context do
      for amounts <- [["5000.00"], ["615.00", "615.00"]] do
        invoice = invoice!("1000.00", context, %{paid_on: LocalDate.today()})
        expect_payment!(invoice, context)
        for amount <- amounts, do: connect!(invoice, transfer!(amount, context), context)

        assert refused_as_expected?(invoice, transfer!("1230.00", context), context)
      end
    end

    test "takes one transfer for it and another invoice in the other order too", context do
      invoice = invoice!("1000.00", context, %{paid_on: LocalDate.today()})
      expect_payment!(invoice, context)
      other = invoice!("500.00", context)

      both = transfer!("738.00", context)
      connect!(invoice, both, context)
      connect!(other, both, context)
      assert linked?(invoice, both, context) and linked?(other, both, context)
    end

    test "takes a payment in another currency, which nothing can compare", context do
      invoice = invoice!("1000.00", context, %{paid_on: LocalDate.today()})
      expect_payment!(invoice, context)

      euro = transfer!("300.00", context, %{amount: Money.new!(:EUR, "300.00")})
      connect!(invoice, euro, context)
      assert linked?(invoice, euro, context)
    end

    test "takes a later transfer when a transfer paid it and the expectation stays", context do
      invoice = invoice!("1000.00", context, %{paid_on: LocalDate.today()})
      expect_payment!(invoice, context)

      # As the wizard links the transfer that paid the pro forma.
      assert {:ok, _linked} =
               Invoicing.connect_transaction_to_invoices(
                 transfer!("1230.00", context).id,
                 [{:sales, invoice.id}],
                 context.scope
               )

      # The expected money is there, so another transfer of the same amount is something else.
      for amount <- ["123.00", "1230.00"] do
        later = transfer!(amount, context)
        connect!(invoice, later, context)
        assert linked?(invoice, later, context)
      end
    end
  end

  test "unlinks a transfer named twice", context do
    invoice = invoice!("1000.00", context)
    transfer = transfer!("1230.00", context)
    connect!(invoice, transfer, context)

    Invoicing.disconnect_sales_invoice_transactions!(invoice, [transfer.id, transfer.id], scope: context.scope)

    refute linked?(invoice, transfer, context)

    paid = invoice!("1000.00", context, %{paid_on: LocalDate.today()})
    expected = expect_payment!(paid, context)

    for {action, fulfilled?} <- [
          {&Finances.connect_expected_transaction_transactions!/3, true},
          {&Finances.disconnect_expected_transaction_transactions!/3, false}
        ] do
      action.(expected, [transfer.id, transfer.id], scope: context.scope)
      assert Ash.load!(expected, :is_fulfilled, scope: context.scope).is_fulfilled == fulfilled?
    end
  end

  describe "a link of a transfer that changed meanwhile" do
    test "keeps its part when the bank lowered the transfer below what it pays", context do
      first = invoice!("1000.00", context)
      second = invoice!("1000.00", context)
      transfer = transfer!("100.00", context)
      assert {:ok, _invoice} = connect_part(first, transfer, "10.00", context)
      assert {:ok, _invoice} = connect_part(second, transfer, "90.00", context)
      Ash.Seed.update!(transfer, %{amount: pln("70.00")})

      connect!(first, transfer, context)
      assert parts(first, context) == %{transfer.id => pln("10.00")}
    end

    test "is restored with a part of zero, also when the invoice was cancelled", context do
      invoice = invoice!("1000.00", context)
      connect!(invoice, transfer!("1230.00", context), context)
      second = transfer!("1230.00", context)
      connect!(invoice, second, context)
      correct!(invoice, "0.00", context)

      links = unlink!(second, context)
      assert undo(second, links, context) == {:ok, :restored}
      assert parts(invoice, context)[second.id] == pln("0.00")
      assert left(second, context) == pln("1230.00")
    end

    test "is restored with what the invoice asks for after a correction lowered it", context do
      invoice = invoice!("1000.00", context)
      transfer = transfer!("1230.00", context)
      connect!(invoice, transfer, context)
      correct!(invoice, "800.00", context)

      links = unlink!(transfer, context)
      assert undo(transfer, links, context) == {:ok, :restored}
      assert parts(invoice, context) == %{transfer.id => pln("984.00")}
      assert left(transfer, context) == pln("246.00")
    end

    test "is restored with a part of zero when a correction left the seller owing money",
         context do
      invoice = invoice!("1000.00", context, %{ksef_invoice_kind: :settlement})

      Ash.Seed.seed!(SalesInvoiceSettlementEntry, %{
        sales_invoice_id: invoice.id,
        organization_id: context.scope.tenant,
        index: 0,
        kind: :deduction,
        amount: Decimal.new(500),
        reason: "Zaliczka"
      })

      transfer = transfer!("730.00", context)
      connect!(invoice, transfer, context)
      correct!(invoice, "200.00", context)

      links = unlink!(transfer, context)
      assert undo(transfer, links, context) == {:ok, :restored}
      assert parts(invoice, context) == %{transfer.id => pln("0.00")}
    end

    test "is not restored once someone linked the transfer again", context do
      invoice = invoice!("1000.00", context)
      transfer = transfer!("1230.00", context)
      assert {:ok, _invoice} = connect_part(invoice, transfer, "500.00", context)

      links = unlink!(transfer, context)
      assert {:ok, _invoice} = connect_part(invoice, transfer, "700.00", context)

      assert undo(transfer, links, context) == {:ok, :linked_meanwhile}
      assert parts(invoice, context) == %{transfer.id => pln("700.00")}
    end

    test "leaves a transfer in the invoice's new currency without a part", context do
      invoice = invoice!("1000.00", context)
      connect!(invoice, transfer!("1230.00", context), context)
      correct!(invoice, "500.00", context, %{currency: "EUR"})
      euro = transfer!("1.00", context, %{amount: Money.new!(:EUR, "100.00")})

      assert {:error, _error} =
               Invoicing.connect_sales_invoice_transactions(
                 invoice,
                 [euro.id],
                 %{amount: euro.amount},
                 scope: context.scope
               )

      connect!(invoice, euro, context)
      assert Map.fetch!(parts(invoice, context), euro.id) == nil
    end
  end

  describe "what a correction takes off a paid invoice" do
    test "is free after the pass and can be given back", context do
      invoice = invoice!("1000.00", context)
      transfer = transfer!("1230.00", context)
      connect!(invoice, transfer, context)
      correct!(invoice, "813.01", context)

      match!(context)
      assert state(invoice, context) == {:matched, pln("0.00")}
      assert left(transfer, context) == pln("230.00")

      refund = refund!("-230.00", context)

      assert [%{transaction_id: id}] =
               Finances.suggest_transaction_refunds!(refund.id, scope: context.scope)

      assert id == transfer.id
      Finances.connect_transaction_refund!(refund, transfer.id, scope: context.scope)
      assert left(transfer, context) == pln("0.00")

      match!(context)
      assert parts(invoice, context) == %{transfer.id => pln("1000.00")}
    end

    test "is free for the invoice issued again after a cancellation", context do
      cancelled = invoice!("1000.00", context)
      transfer = naming!(cancelled, "1230.00", context)
      match!(context)
      assert linked?(cancelled, transfer, context)

      correct!(cancelled, "0.00", context)
      reissued = invoice!("1000.00", context)
      match!(context)

      # The transfer stays where it was until a person moves its money.
      assert parts(cancelled, context) == %{transfer.id => pln("0.00")}
      assert state(reissued, context) == {:pending, pln("1230.00")}
      assert left(transfer, context) == pln("1230.00")
      assert next_invoice(transfer, context) == reissued.id

      connect!(reissued, transfer, context)
      assert state(reissued, context) == {:matched, pln("0.00")}

      match!(context)
      assert left(transfer, context) == pln("0.00")
    end

    test "comes off the payments booked last, and only by the matching pass", context do
      invoice = invoice!("1000.00", context)

      [first, second, third] =
        for {amount, days} <- [{"730.00", -3}, {"300.00", -2}, {"200.00", -1}] do
          transfer!(amount, context, %{booking_date: Date.add(LocalDate.today(), days)})
        end

      for transfer <- [third, first, second], do: connect!(invoice, transfer, context)
      correct!(invoice, "600.00", context)
      match!(context)

      assert parts(invoice, context) == %{
               first.id => pln("730.00"),
               second.id => pln("8.00"),
               third.id => pln("0.00")
             }

      refute Ash.can?({invoice, :release_overpaid_amount}, context.scope)
    end

    test "stays free after the cancelled invoice is unlinked and that is undone", context do
      invoice = invoice!("1000.00", context)
      transfer = transfer!("1230.00", context)
      connect!(invoice, transfer, context)
      correct!(invoice, "0.00", context)
      match!(context)

      links = unlink!(transfer, context)
      assert undo(transfer, links, context) == {:ok, :restored}
      assert parts(invoice, context) == %{transfer.id => pln("0.00")}
      assert left(transfer, context) == pln("1230.00")
    end

    test "is recorded once when two passes found the same invoice", context do
      invoice = invoice!("1000.00", context)
      connect!(invoice, transfer!("1230.00", context), context)
      correct!(invoice, "500.00", context)

      results = for _pass <- 1..2, do: release(invoice, context)

      assert [_event] =
               Events.list_events!(
                 %{
                   record_ids: [invoice.id],
                   resource: SalesInvoice,
                   actions: [:release_overpaid_amount]
                 },
                 scope: context.scope
               )

      assert results == [{:ok, :released}, {:ok, :unchanged}]
    end

    test "is not worked out across currencies", context do
      invoice = invoice!("1000.00", context)
      transfer = transfer!("1230.00", context)
      connect!(invoice, transfer, context)
      correct!(invoice, "500.00", context, %{currency: "EUR"})

      match!(context)
      assert release(invoice, context) == {:ok, :unchanged}
      assert parts(invoice, context) == %{transfer.id => pln("1230.00")}
    end

    test "is not known when a link settles the whole invoice", context do
      invoice = invoice!("1000.00", context)
      part = transfer!("1230.00", context)
      connect!(invoice, part, context)
      whole = transfer!("100.00", context)

      Ash.Seed.seed!(SalesInvoiceTransaction, %{
        sales_invoice_id: invoice.id,
        transaction_id: whole.id,
        organization_id: context.scope.tenant
      })

      correct!(invoice, "500.00", context)
      match!(context)
      assert parts(invoice, context) == %{part.id => pln("1230.00"), whole.id => nil}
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

  defp connect_part(invoice, transfer, amount, %{scope: scope}),
    do: Invoicing.connect_sales_invoice_transactions(invoice, [transfer.id], %{amount: pln(amount)}, scope: scope)

  defp unlink!(transfer, %{scope: scope}), do: unlink_transfer!(transfer, scope)

  defp undo(transfer, links, %{scope: scope}), do: Invoicing.restore_invoice_links(transfer.id, links, scope)

  defp release(invoice, %{scope: scope}),
    do: Invoicing.release_sales_invoice_overpaid_amount(invoice, InvoiceMatching.matcher_scope(scope.tenant))

  # The invoice the transfer's page offers its overpayment to.
  defp next_invoice(transfer, %{scope: scope}) do
    transfer =
      Ash.load!(transfer, [:overpaid?, :unassigned_amount, :sales_invoices], scope: scope)

    with %{id: id} <- InvoiceMatching.next_invoice_for_overpayment(transfer, scope), do: id
  end

  defp match!(%{scope: scope}),
    do: :ok = scope.tenant |> InvoiceMatching.matcher_scope() |> InvoiceMatching.match_sales_invoices()

  defp linked?(invoice, transfer, %{scope: scope}),
    do: Enum.any?(Ash.load!(invoice, :transactions, scope: scope).transactions, &(&1.id == transfer.id))

  defp parts(invoice, %{scope: scope}) do
    for link <- Ash.load!(invoice, :transactions_join_assoc, scope: scope).transactions_join_assoc,
        into: %{},
        do: {link.transaction_id, link.amount && Money.round(link.amount)}
  end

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

  defp refused_as_expected?(invoice, transfer, %{scope: scope}) do
    case Invoicing.connect_sales_invoice_transactions(invoice, [transfer.id], scope: scope) do
      {:ok, _invoice} ->
        false

      {:error, error} ->
        assert Exception.message(error) =~ "Link the transfer to its expected payment instead."
        true
    end
  end

  defp expect_payment!(invoice, %{scope: scope}) do
    expected =
      Ash.Seed.seed!(ExpectedTransaction, %{
        organization_id: scope.tenant,
        date: LocalDate.today(),
        amount: pln("1230.00"),
        description: invoice.invoice_number
      })

    Ash.Seed.seed!(SalesInvoiceExpectedTransaction, %{
      organization_id: scope.tenant,
      sales_invoice_id: invoice.id,
      expected_transaction_id: expected.id
    })

    expected
  end

  defp fulfil!(expected, %{scope: scope} = context) do
    Finances.connect_expected_transaction_transactions!(
      expected,
      [transfer!("1230.00", context).id],
      scope: scope
    )
  end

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

  defp correct!(invoice, net, context, attributes \\ %{}) do
    correction = %{
      ksef_invoice_kind: :kor,
      corrected_invoice_id: invoice.id,
      ksef_number: "1234563218-20270107-62EAFD400000-#{System.unique_integer([:positive])}"
    }

    invoice!(net, context, Map.merge(correction, attributes))
  end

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
