defmodule Firmowid.Invoicing.CostPartialPaymentsTest do
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures, only: [unlink_transfer!: 2]

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CostInvoiceTransaction
  alias Firmowid.Invoicing.CostInvoiceTransfers
  alias Firmowid.Invoicing.InboxCosts
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  setup do
    admin = admin_fixture()

    %{
      scope: %Scope{actor: admin, tenant: admin.member.organization_id},
      account: bank_account_fixture!(admin)
    }
  end

  describe "a cost invoice paid in parts" do
    test "waits for the rest and is paid once it comes", context do
      invoice = invoice!("-1230.00", context)
      first = transfer!("-1000.00", context)
      assert to_pay(context) == %{invoice.id => pln("1230.00")}

      connect!(invoice, first, context)
      assert status(invoice, context) == :pending
      assert listed(:pending, context) == [invoice.id]
      assert listed(:matched, context) == []
      assert to_pay(context) == %{invoice.id => pln("230.00")}
      assert overdue(context) == [invoice.id]
      assert [%{amount: "230,00" <> _}] = InboxCosts.list(:waiting, context.scope)

      # The jobs that read invoices see the parts too.
      for role <- [:analysis_reader, :ksef_digest, :tax_forecaster] do
        tenant = context.scope.tenant
        reader = %Scope{actor: %SystemActor{org_id: tenant, role: role}, tenant: tenant}
        assert status(invoice, %{scope: reader}) == :pending
        assert left(invoice, %{scope: reader}) == pln("230.00")
      end

      connect!(invoice, transfer!("-230.00", context), context)
      assert status(invoice, context) == :matched
      assert listed(:pending, context) == []
      assert listed(:matched, context) == [invoice.id]
      assert to_pay(context) == %{}
      assert overdue(context) == []

      Invoicing.disconnect_cost_invoice_transactions!(invoice, [first.id], scope: context.scope)
      assert status(invoice, context) == :pending
      assert to_pay(context) == %{invoice.id => pln("1000.00")}
    end

    test "stays paid when it was linked before amounts were kept", context do
      invoice = invoice!("-1230.00", context)
      seed_link!(invoice, transfer!("-1000.00", context), context)

      assert status(invoice, context) == :matched
      assert to_pay(context) == %{}
    end

    test "waits again when a correction raises it", context do
      number = "1234563218-20270107-62EAFD400000-C1"
      invoice = invoice!("-1230.00", context, %{ksef_number: number})
      connect!(invoice, transfer!("-1230.00", context), context)
      assert status(invoice, context) == :matched

      invoice!("-123.00", context, %{invoice_type: :kor, original_invoice_ksef_number: number})
      assert status(invoice, context) == :pending
      assert left(invoice, context) == pln("123.00")
    end

    test "is skipped when the rest was settled elsewhere", context do
      invoice = invoice!("-1230.00", context)
      invoice = connect!(invoice, transfer!("-1000.00", context), context)
      Invoicing.skip_cost_invoice!(invoice, scope: context.scope)

      assert status(invoice, context) == :skipped
      assert to_pay(context) == %{}
    end

    test "asks only for what was not paid before the issue, also before any transfer", context do
      part = invoice!("-1000.00", context, %{paid_before_issue: Decimal.new("400.00")})
      whole = invoice!("-1000.00", context, %{paid_before_issue: Decimal.new("1000.00")})

      assert to_pay(context) == %{part.id => pln("600.00")}
      assert overdue(context) == [part.id]
      assert [%{amount: "600,00" <> _}] = InboxCosts.list(:waiting, context.scope)
      # Its payment is still to be matched.
      assert status(whole, context) == :pending

      for invoice <- [part, whole],
          do: Invoicing.skip_cost_invoice!(invoice, scope: context.scope)

      assert [%{amount: "600,00" <> _}] = InboxCosts.list(:skipped, context.scope)
    end

    test "counts a payment before the issue once when only one of two copies states it",
         context do
      attrs = %{invoice_identifier: "FV/1", seller_nip: "1234563218"}
      silent = invoice!("-100.00", context, attrs)
      stated = Map.merge(attrs, %{ksef_number: "KSEF-1", paid_before_issue: Decimal.new("40.00")})
      stated = invoice!("-100.00", context, stated)

      before = transfer!("-40.00", context, %{booking_date: Date.add(silent.issue_date, -1)})
      connect!(silent, before, context)
      connect!(stated, transfer!("-20.00", context), context)

      assert [left] = Invoicing.list_payables!(%{}, scope: context.scope).totals
      assert Money.equal?(left, pln("40.00"))
    end

    test "is closed by itself only by a transfer that names it and pays exactly the rest",
         context do
      invoice = invoice!("-1230.00", context)
      title = %{remittance_information_unstructured: invoice.invoice_identifier}
      connect!(invoice, transfer!("-1000.00", context, title), context)

      transfer!("-229.00", context, title)
      unnamed = transfer!("-230.00", context)
      match!(context)
      assert status(invoice, context) == :pending

      Ash.Seed.update!(unnamed, title)
      match!(context)
      assert status(invoice, context) == :matched
      assert parts(invoice, context)[unnamed.id] == pln("230.00")
    end
  end

  describe "the part of a cost invoice a transfer pays" do
    test "is what the transfer has and the invoice still needs", context do
      invoice = invoice!("-1230.00", context)
      first = transfer!("-1000.00", context)
      second = transfer!("-500.00", context)

      connect!(invoice, first, context)
      assert left(invoice, context) == pln("230.00")

      connect!(invoice, second, context)
      assert left(invoice, context) == pln("0.00")
      assert parts(invoice, context) == %{first.id => pln("1000.00"), second.id => pln("230.00")}

      Invoicing.disconnect_cost_invoice_transactions!(invoice, [first.id], scope: context.scope)
      assert left(invoice, context) == pln("1000.00")

      # Linked again, it takes what it has left.
      connect!(invoice, second, context)
      assert left(invoice, context) == pln("730.00")
    end

    test "never adds up to more than the transfer", context do
      transfer = transfer!("-1000.00", context)

      [first, second, third] =
        for amount <- ~w(-700.00 -700.00 -50.00), do: invoice!(amount, context)

      connect!(first, transfer, context)
      connect!(second, transfer, context)

      assert parts(second, context) == %{transfer.id => pln("300.00")}
      assert left(second, context) == pln("400.00")
      assert {:error, error} = connect(third, transfer, context)
      assert Exception.message(error) =~ "has nothing left"
    end

    test "counts a link made before amounts were kept as the whole invoice", context do
      transfer = transfer!("-1000.00", context)
      old = invoice!("-700.00", context)
      seed_link!(old, transfer, context)
      assert left(old, context) == pln("0.00")

      connect!(old, transfer, context)
      assert parts(old, context) == %{transfer.id => nil}

      next = invoice!("-700.00", context)
      connect!(next, transfer, context)
      assert parts(next, context) == %{transfer.id => pln("300.00")}
    end

    test "leaves out what was paid before the issue", context do
      invoice = invoice!("-1230.00", context, %{paid_before_issue: Decimal.new("500.00")})

      prepayment = prepayment!(invoice, context)
      rest = transfer!("-730.00", context)

      assert left(invoice, context) == pln("730.00")
      connect!(invoice, prepayment, context)
      assert left(invoice, context) == pln("730.00")

      connect!(invoice, rest, context)
      assert left(invoice, context) == pln("0.00")

      assert parts(invoice, context) == %{
               prepayment.id => pln("0.00"),
               rest.id => pln("730.00")
             }

      # A prepayment that equals the rest, alone or as one of two.
      for {amount, before} <- [{"-1000.00", "500.00"}, {"-1500.00", "1000.00"}] do
        invoice = invoice!(amount, context, %{paid_before_issue: Decimal.new(before)})
        connect!(invoice, prepayment!(invoice, context), context)
        assert left(invoice, context) == pln("500.00")
      end

      # The rest paid on the day of the issue.
      same_day = invoice!("-1230.00", context, %{paid_before_issue: Decimal.new("500.00")})

      connect!(
        same_day,
        transfer!("-730.00", context, %{booking_date: same_day.issue_date}),
        context
      )

      assert left(same_day, context) == pln("0.00")
    end

    test "is not worked out for a refund and another currency, which settle the invoice whole",
         context do
      for transfer <- [
            transfer!("100.00", context),
            transfer!(Money.new!(:EUR, "-250.00"), context)
          ] do
        invoice = invoice!("-1230.00", context)
        connect!(invoice, transfer, context)

        assert parts(invoice, context) == %{transfer.id => nil}
        assert left(invoice, context) == pln("0.00")
      end
    end

    test "is left out by automatic matching when only a small rest stays", context do
      for {paid, part} <- [{"-1220.00", nil}, {"-1200.00", pln("1200.00")}] do
        invoice = invoice!("-1230.00", context)
        transfer = transfer!(paid, context)

        assert {:ok, _invoices} =
                 Invoicing.connect_transaction_to_invoices(
                   transfer.id,
                   [{:cost, invoice.id}],
                   context.scope,
                   %{source: :auto_match, confidence_score: 0.99}
                 )

        assert parts(invoice, context) == %{transfer.id => part}
      end
    end

    test "comes back when an unlinking is undone", context do
      transfer = transfer!("-1000.00", context)
      [first, second] = invoices = for _ <- 1..2, do: invoice!("-700.00", context)
      for invoice <- invoices, do: connect!(invoice, transfer, context)

      links = unlink!(transfer, context)
      assert undo(transfer, Enum.reverse(links), context) == {:ok, :restored}

      assert parts(first, context) == %{transfer.id => pln("700.00")}
      assert parts(second, context) == %{transfer.id => pln("300.00")}
    end

    test "comes back as what the invoice still needs when a correction lowered it", context do
      number = "1234563218-20270107-62EAFD400000-C1"
      invoice = invoice!("-100.00", context, %{ksef_number: number})
      first = transfer!("-60.00", context)
      second = transfer!("-40.00", context)
      for transfer <- [first, second], do: connect!(invoice, transfer, context)

      correction = %{invoice_type: :kor, original_invoice_ksef_number: number}
      invoice!("20.00", context, correction)
      links = unlink!(second, context)
      assert undo(second, links, context) == {:ok, :restored}
      assert parts(invoice, context) == %{first.id => pln("60.00"), second.id => pln("20.00")}

      # What the second has left pays another invoice.
      other = invoice!("-50.00", context)
      connect!(other, second, context)
      assert parts(other, context) == %{second.id => pln("20.00")}

      # A correction that cancels the invoice leaves nothing for the first to pay.
      invoice!("80.00", context, correction)
      links = unlink!(first, context)
      assert undo(first, links, context) == {:ok, :restored}
      assert parts(invoice, context)[first.id] == pln("0.00")
    end
  end

  defp unlink!(transfer, %{scope: scope}), do: unlink_transfer!(transfer, scope)

  defp undo(transfer, links, %{scope: scope}), do: Invoicing.restore_invoice_links(transfer.id, links, scope)

  defp connect!(invoice, transfer, context) do
    {:ok, invoice} = connect(invoice, transfer, context)
    invoice
  end

  defp connect(invoice, transfer, %{scope: scope}),
    do: Invoicing.connect_cost_invoice_transactions(invoice, [transfer.id], scope: scope)

  defp status(invoice, %{scope: scope}),
    do: Ash.load!(invoice, [:reconciliation_status], scope: scope).reconciliation_status

  defp listed(status, context), do: list(%{reconciliation: status}, context)
  defp overdue(context), do: list(%{overdue_on: LocalDate.today()}, context)

  defp list(arguments, %{scope: scope}), do: arguments |> Invoicing.list_cost_invoices!(scope: scope) |> Enum.map(& &1.id)

  defp to_pay(%{scope: scope}) do
    for %{transfer: transfer} <- CostInvoiceTransfers.list(scope),
        into: %{},
        do: {transfer.id, Money.round(transfer.amount)}
  end

  defp match!(%{scope: scope}),
    do: scope.tenant |> InvoiceMatching.matcher_scope() |> InvoiceMatching.match_cost_invoices()

  defp left(invoice, %{scope: scope}),
    do: Money.round(Ash.load!(invoice, [:outstanding_amount], scope: scope).outstanding_amount)

  defp parts(invoice, %{scope: scope}) do
    for link <- Ash.load!(invoice, :transactions_join_assoc, scope: scope).transactions_join_assoc,
        into: %{},
        do: {link.transaction_id, link.amount && Money.round(link.amount)}
  end

  defp invoice!(amount, %{scope: scope}, attrs \\ %{}) do
    today = LocalDate.today()

    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(
        %{
          organization_id: scope.tenant,
          seller: "Acme Sp. z o.o.",
          amount: pln(amount),
          issue_date: Date.add(today, -10),
          sale_date: Date.add(today, -10),
          due_date: Date.add(today, -1),
          payment_method: :bank_transfer,
          invoice_identifier: "FV/#{System.unique_integer([:positive])}"
        },
        attrs
      ),
      tenant: scope.tenant
    )
  end

  defp seed_link!(invoice, transfer, %{scope: scope}) do
    Ash.Seed.seed!(
      CostInvoiceTransaction,
      %{
        cost_invoice_id: invoice.id,
        transaction_id: transfer.id,
        organization_id: scope.tenant
      },
      tenant: scope.tenant
    )
  end

  defp prepayment!(invoice, context), do: transfer!("-500.00", context, %{booking_date: Date.add(invoice.issue_date, -3)})

  defp transfer!(amount, %{scope: scope, account: account}, attrs \\ %{}) do
    amount = if is_binary(amount), do: pln(amount), else: amount

    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          organization_id: scope.tenant,
          bank_account_id: account.id,
          amount: amount,
          booking_date: LocalDate.today(),
          value_date: LocalDate.today(),
          creditor_name: "Acme Sp. z o.o.",
          internal_transaction_id: Ash.UUID.generate()
        },
        attrs
      ),
      tenant: scope.tenant
    )
  end

  defp pln(amount), do: Money.new!(:PLN, amount)
end
