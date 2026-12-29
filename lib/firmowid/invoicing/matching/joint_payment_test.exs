defmodule Firmowid.Invoicing.Matching.JointPaymentTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures, only: [seed_sales_invoice!: 2]

  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction.Fulfilment
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.HistoryReconciliation
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.RegressionPredictor
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Repo
  alias Firmowid.Scope

  # As a card terminal writes it, too unlike the seller's name to prove anything.
  @recipient "www.top-up.example Warszawa"

  # `@tag :unnamed_groups` turns on the groups that no title names.
  setup tags do
    if tags[:unnamed_groups] do
      Application.put_env(:firmowid, :unnamed_groups, true)
      on_exit(fn -> Application.delete_env(:firmowid, :unnamed_groups) end)
    end

    admin = admin_fixture()

    context = %{
      organization_id: admin.member.organization_id,
      scope: %Scope{actor: admin, tenant: admin.member.organization_id},
      account: bank_account_fixture!(admin)
    }

    # A person linked the seller's previous invoice, so its recipient is known.
    previous = invoice!(context, "-50.00", ~D[2027-01-05])
    paid = transfer!(context, "-50.00", ~D[2027-01-04])
    Invoicing.connect_cost_invoice_transactions!(previous, [paid.id], scope: context.scope)

    Map.put(context, :previous, previous)
  end

  describe "a group no title names, unless the measurement turns it on" do
    setup :two_invoices

    test "is not linked, whichever side it is seen from", context do
      [first, _second] = context.invoices
      joint = transfer!(context, "-230.00", ~D[2027-02-05])

      instalments =
        for amount <- ["-150.00", "-50.00"], do: transfer!(context, amount, ~D[2027-01-20])

      match!(context)

      assert Enum.map(context.invoices, &linked(&1, context)) == [[], []]
      assert ids([joint | instalments]) -- pending(context) == []

      matcher = InvoiceMatching.matcher_scope(context.organization_id)

      assert InvoiceMatching.judge_joint_pair(CostInvoice, first.id, joint.id, matcher) ==
               %{invoice: {:uncertain, :not_named}, transfer: {:uncertain, :not_named}}
    end

    for {state, tags} <- [{"off", []}, {"on", [unnamed_groups: true]}] do
      @tag tags
      test "#{if tags == [], do: "leaves alone", else: "holds back"} a pair it competes with when #{state}",
           context do
        [first, second] = context.invoices
        joint = transfer!(context, "-230.00", ~D[2027-02-05])

        single =
          transfer!(context, "-200.00", ~D[2027-02-01], %{
            creditor_name: first.seller,
            remittance_information_unstructured: first.invoice_identifier
          })

        matcher = InvoiceMatching.matcher_scope(context.organization_id)
        judged = InvoiceMatching.judge_pair(CostInvoice, first.id, single.id, matcher)
        match!(context)

        if context[:unnamed_groups] do
          assert judged == {:uncertain, :rival}
          assert linked(first, context) == []
        else
          assert judged == :certain
          assert linked(first, context) == [single.id]
        end

        assert linked(second, context) == []
        assert joint.id in pending(context)
      end
    end
  end

  describe "one invoice for everything paid since the previous one" do
    @describetag :unnamed_groups

    setup context do
      transfers =
        for {amount, day} <- [
              {"-10.00", ~D[2027-01-08]},
              {"-25.00", ~D[2027-01-20]},
              {"-25.00", ~D[2027-02-03]}
            ],
            do: transfer!(context, amount, day)

      %{invoice: invoice!(context, "-60.00", ~D[2027-02-05]), transfers: transfers}
    end

    test "is linked to all these transfers, and none of the next month", context do
      next = transfer!(context, "-10.00", ~D[2027-02-06])
      match!(context)

      assert linked(context.invoice, context) == ids(context.transfers)
      assert next.id in pending(context)
    end

    test "waits while a transfer is missing", context do
      later = invoice!(context, "-70.00", ~D[2027-03-05])
      transfer!(context, "-45.00", ~D[2027-02-20])
      match!(context)

      assert linked(context.invoice, context) == ids(context.transfers)
      assert linked(later, context) == []

      last = transfer!(context, "-25.00", ~D[2027-03-01])
      match!(context)
      assert last.id in linked(later, context)
    end

    test "is left when the seller has an invoice without an issue date", context do
      invoice!(context, "-15.00", ~D[2027-01-15], %{issue_date: nil})
      assert_left(context)
    end

    test "is left when the previous invoice is not paid", context do
      invoice!(context, "-99.00", ~D[2027-01-07])
      assert_left(context)
    end

    test "is left when a transfer that is not among them names it", context do
      transfer =
        transfer!(context, "-20.00", ~D[2027-03-01], %{
          creditor_name: "Acme Mobile",
          remittance_information_unstructured: "Rata, #{context.invoice.invoice_identifier}"
        })

      assert_left(context)
      assert transfer.id in pending(context)
    end

    # Whoever works for the company may also issue it invoices.
    for {kind, reason} <- [
          {:team_account, "goes to the account of someone of the team"},
          {:paid_salary, "goes to whom a salary was paid before"},
          {:title, "is titled as a salary"},
          {:zus, "goes to a ZUS account"},
          {:own_account, "goes to the company's own account"},
          {:expected, "is as large as an expected payment"},
          {:assigned, "is assigned to a salary"},
          {:skipped, "is skipped"}
        ] do
      test "is left when one of the transfers #{reason}", context do
        never_invoiced!(unquote(kind), hd(context.transfers), context)
        assert_left(context)
      end
    end

    for {kind, amount, paid} <- [
          {"an expected payment", "-60.00", nil},
          {"what is left of an expected payment", "-100.00", "-40.00"}
        ] do
      test "is left when all of the transfers together are as large as #{kind}", context do
        expected!(context, pln(unquote(amount)), unquote(paid))
        assert_left(context)
      end
    end

    test "is left when one of the transfers is as large as what is left of an expected payment",
         context do
      expected!(context, pln("-65.00"), "-40.00")
      assert_left(context)
    end

    test "is left when nobody can tell what is left of the seller's expected payment", context do
      expected!(context, Money.new!(:EUR, "-100.00"), "-40.00", %{counterparty_name: "Top-up"})
      assert_left(context)
    end

    test "is left when the title of one of the transfers has another purpose", context do
      context.transfers
      |> hd()
      |> Ash.Seed.update!(%{remittance_information_unstructured: "Kaucja za sprzęt"})

      assert_left(context)
    end

    test "is left when one of the transfers paid for a one-off purchase", context do
      [first | _] = context.transfers
      one_off = transfer!(context, "-40.00", ~D[2027-01-25])
      assert_left(context)

      # Without the invoice of the purchase only the sum tells.
      matcher = InvoiceMatching.matcher_scope(context.organization_id)

      assert %{invoice: {:uncertain, :sum_differs}} =
               InvoiceMatching.judge_joint_pair(
                 CostInvoice,
                 context.invoice.id,
                 first.id,
                 matcher
               )

      invoice = invoice!(context, "-40.00", ~D[2027-01-25])

      # Unpaid, it is the previous invoice whose payments these may be.
      assert %{invoice: {:uncertain, :previous_not_paid}} =
               InvoiceMatching.judge_joint_pair(
                 CostInvoice,
                 context.invoice.id,
                 first.id,
                 matcher
               )

      # Paid, it leaves too few transfers since.
      Invoicing.connect_cost_invoice_transactions!(invoice, [one_off.id], scope: context.scope)
      assert_left(context)
    end

    test "is left when a transfer in another currency to the seller is among them", context do
      transfer!(context, "-5.00", ~D[2027-01-15], %{amount: Money.new!(:EUR, "-5.00")})
      assert_left(context)
    end

    test "is left when an earlier invoice may be of the seller under another name", context do
      invoice!(context, "-99.00", ~D[2027-01-15], %{
        seller: "ACME-MOBILE Polska",
        seller_display_name: "Acme PL"
      })

      assert_left(context)
    end

    test "is left when one transfer pays exactly as much", context do
      transfer!(context, "-60.00", ~D[2027-02-10], %{creditor_name: "Payment service"})
      assert_left(context)
    end

    test "is left when the seller issued two invoices that day", context do
      invoice!(context, "-15.00", ~D[2027-02-05])
      assert_left(context)
    end

    test "is left when the recipient also takes payments for another seller", context do
      other =
        invoice!(context, "-80.00", ~D[2027-01-05], %{
          seller: "Other Sp. z o.o.",
          seller_display_name: "Other"
        })

      paid = transfer!(context, "-80.00", ~D[2027-01-04])
      Invoicing.connect_cost_invoice_transactions!(other, [paid.id], scope: context.scope)
      assert_left(context)
    end

    test "is left when transfers of either boundary day fit", context do
      match!(context)
      invoice = invoice!(context, "-35.00", ~D[2027-03-05])
      for day <- [~D[2027-02-05], ~D[2027-03-05]], do: transfer!(context, "-10.00", day)
      transfer!(context, "-20.00", ~D[2027-02-20])
      transfer!(context, "-5.00", ~D[2027-02-21])
      match!(context)

      assert linked(invoice, context) == []
    end

    test "is left when a title names another invoice", context do
      match!(context)

      transfers = [
        transfer!(context, "-30.00", ~D[2027-02-10], %{
          remittance_information_unstructured: "Faktura nr 8/03/2027"
        }),
        transfer!(context, "-40.00", ~D[2027-02-11])
      ]

      invoice = invoice!(context, "-70.00", ~D[2027-03-05], %{invoice_identifier: "FV 9/03/2027"})
      match!(context)

      assert linked(invoice, context) == []
      assert ids(transfers) -- pending(context) == []
    end

    test "is not linked again after a person undid one of the links", context do
      match!(context)
      [first | _] = context.transfers

      Invoicing.disconnect_cost_invoice_transactions!(
        context.invoice,
        Enum.map(context.transfers, & &1.id),
        scope: context.scope
      )

      assert_left(context)
      assert first.id in pending(context)
    end

    test "is left when one of the transfers was booked before the rule started", context do
      [first | _] = context.transfers
      Ash.Seed.update!(first, %{booking_date: ~D[2026-12-28], value_date: ~D[2026-12-28]})
      Ash.Seed.update!(context.previous, %{issue_date: ~D[2026-12-20], due_date: ~D[2026-12-20]})
      assert_left(context)
    end

    test "waits while the history of the company is being imported", context do
      imported =
        invoice!(context, "-15.00", ~D[2025-06-05], %{
          ksef_number: "KSEF-HISTORY",
          awaiting_history_reconciliation: true
        })

      assert_left(context)

      Ash.Seed.update!(imported, %{awaiting_history_reconciliation: false})
      paid = transfer!(context, "-15.00", ~D[2025-06-05])
      Invoicing.connect_cost_invoice_transactions!(imported, [paid.id], scope: context.scope)
      match!(context)
      assert linked(context.invoice, context) == ids(context.transfers)
    end

    test "is left when the search for groups fails, and pairs are still linked", context do
      {invoice, transfer} = other_pair!(context)
      never_invoiced!(:expected, hd(context.transfers), context)
      matcher = InvoiceMatching.matcher_scope(context.organization_id)

      # Only the search for groups reads it, and no such currency can be read.
      Repo.query!("UPDATE expected_transactions SET amount = ROW('QQQ', 1)::money_with_currency")

      # The measurement asks these, and they tell what the pass would do.
      assert InvoiceMatching.judge_pair(CostInvoice, invoice.id, transfer.id, matcher) == :certain

      assert InvoiceMatching.judge_joint_pair(
               CostInvoice,
               context.invoice.id,
               hd(context.transfers).id,
               matcher
             ) == %{invoice: {:uncertain, :failed}, transfer: {:uncertain, :failed}}

      assert {:error, %InvoiceMatching.PassError{count: 1}} =
               InvoiceMatching.match_cost_invoices(matcher)

      assert linked(invoice, context) == [transfer.id]
      assert linked(context.invoice, context) == []
    end

    test "is not looked for by the import of history", context do
      invoice = Ash.Seed.update!(context.invoice, %{awaiting_history_reconciliation: true})
      assert HistoryReconciliation.reconcile(context.organization_id, 20) == :done

      assert linked(invoice, context) == []
      assert ids(context.transfers) -- pending(context) == []
    end
  end

  @tag :unnamed_groups
  test "an invoice without an issue date keeps no pair from being linked", context do
    undated = invoice!(context, "-70.00", ~D[2027-02-05], %{issue_date: nil})

    {invoice, transfer} = other_pair!(context)

    match!(context)
    assert linked(invoice, context) == [transfer.id]
    assert linked(undated, context) == []
  end

  @tag :unnamed_groups
  test "a recipient no invoice was linked to yet is left for a person", context do
    invoice = invoice!(context, "-60.00", ~D[2027-02-05])

    for {amount, day} <- [{"-35.00", ~D[2027-01-08]}, {"-25.00", ~D[2027-01-20]}],
        do: transfer!(context, amount, day, %{creditor_name: "Unknown shop"})

    match!(context)
    assert linked(invoice, context) == []
  end

  @tag :unnamed_groups
  test "transfers in another currency do not count", context do
    invoice = invoice!(context, "-60.00", ~D[2027-02-05])
    transfer!(context, "-35.00", ~D[2027-01-08])
    transfer!(context, "-25.00", ~D[2027-01-20], %{amount: Money.new!(:EUR, "-25.00")})

    match!(context)
    assert linked(invoice, context) == []
  end

  describe "one transfer for several invoices" do
    @describetag :unnamed_groups
    setup :two_invoices

    test "is linked to all the seller's open invoices", context do
      transfer = transfer!(context, "-230.00", ~D[2027-02-05])
      match!(context)

      for invoice <- context.invoices, do: assert(linked(invoice, context) == [transfer.id])
    end

    test "is left when it pays only some of them and names none", context do
      invoice!(context, "-40.00", ~D[2027-02-02])
      transfer = transfer!(context, "-230.00", ~D[2027-02-05])
      match!(context)

      assert transfer.id in pending(context)
    end

    test "is left when an older invoice of the seller is still open", context do
      # So old that no payment is expected any more.
      invoice!(context, "-230.00", ~D[2026-10-05])
      transfer = transfer!(context, "-230.00", ~D[2027-02-05])
      match!(context)

      assert transfer.id in pending(context)
    end

    for {kind, amount, attrs} <- [
          {"without a due date", "-230.00", %{due_date: nil}},
          {"under another name of the seller", "-99.00", %{seller: "ACME-MOBILE Polska", seller_display_name: "Acme PL"}}
        ] do
      test "is left when another invoice is open #{kind}", context do
        invoice!(context, unquote(amount), ~D[2027-01-10], unquote(Macro.escape(attrs)))
        transfer = transfer!(context, "-230.00", ~D[2027-02-05])
        match!(context)

        assert transfer.id in pending(context)
      end
    end

    test "is left when another transfer names one of them, in any currency", context do
      [first | _] = context.invoices
      transfer = transfer!(context, "-230.00", ~D[2027-02-05])

      transfer!(context, "-47.00", ~D[2027-02-06], %{
        amount: Money.new!(:EUR, "-47.00"),
        remittance_information_unstructured: first.invoice_identifier
      })

      match!(context)
      assert transfer.id in pending(context)

      matcher = InvoiceMatching.matcher_scope(context.organization_id)

      assert %{transfer: {:uncertain, :named_by_another}} =
               InvoiceMatching.judge_joint_pair(CostInvoice, first.id, transfer.id, matcher)
    end

    test "is left when they have two tax IDs, though one of them has none", context do
      # The latest is read first, and it has the name of both.
      for {amount, nip} <- [{"-20.00", "1234563218"}, {"-10.00", "1111111111"}],
          do: invoice!(context, amount, ~D[2027-01-30], %{seller_nip: nip})

      transfer = transfer!(context, "-260.00", ~D[2027-02-05])
      match!(context)
      assert transfer.id in pending(context)
    end

    test "is left when they have two tax IDs, one of them foreign", context do
      for {invoice, tax_id} <- Enum.zip(context.invoices, ["1234563218", "IE 1234567FA"]),
          do: Ash.Seed.update!(invoice, %{seller_nip: tax_id})

      transfer = transfer!(context, "-230.00", ~D[2027-02-05])
      match!(context)
      assert transfer.id in pending(context)
    end

    test "is left when another open invoice has the tax ID of any of them", context do
      [_first, second] = context.invoices
      Ash.Seed.update!(second, %{seller_nip: "1234563218", issue_date: ~D[2027-01-30]})

      invoice!(context, "-99.00", ~D[2027-01-10], %{
        seller: "Globex",
        seller_display_name: "Globex",
        seller_nip: "1234563218"
      })

      transfer = transfer!(context, "-230.00", ~D[2027-02-05])
      match!(context)
      assert transfer.id in pending(context)
    end

    test "is left when the recipient was paid for two companies of that name", context do
      for {amount, nip} <- [{"-20.00", "1234563218"}, {"-10.00", "1111111111"}] do
        invoice = invoice!(context, amount, ~D[2027-01-06], %{seller_nip: nip})
        paid = transfer!(context, amount, ~D[2027-01-06])
        Invoicing.connect_cost_invoice_transactions!(invoice, [paid.id], scope: context.scope)
      end

      transfer = transfer!(context, "-230.00", ~D[2027-02-05])
      match!(context)
      assert transfer.id in pending(context)
    end

    test "is left when its title may name another open invoice", context do
      invoice!(context, "-500.00", ~D[2027-02-01], %{
        seller: "Other Sp. z o.o.",
        seller_display_name: "Other",
        invoice_identifier: "9/02/2027"
      })

      transfer =
        transfer!(context, "-230.00", ~D[2027-02-05], %{
          remittance_information_unstructured: "Rata, 9/02/2027"
        })

      match!(context)
      assert transfer.id in pending(context)
    end

    test "is left when another seller's invoice is for exactly as much", context do
      invoice!(context, "-230.00", ~D[2027-02-01], %{
        seller: "Other Sp. z o.o.",
        seller_display_name: "Other"
      })

      transfer = transfer!(context, "-230.00", ~D[2027-02-05])
      match!(context)

      assert transfer.id in pending(context)
    end
  end

  describe "one transfer whose title names several invoices" do
    setup :two_invoices

    test "is left when its title names one more, which is not here", context do
      title = Enum.map_join(context.invoices, ", ", & &1.invoice_identifier) <> ", AM/7/2"

      transfer =
        transfer!(context, "-230.00", ~D[2027-02-05], %{
          creditor_name: "Acme Mobile",
          remittance_information_unstructured: title
        })

      match!(context)
      assert transfer.id in pending(context)
    end

    test "is linked also when only spaces separate the numbers in its title", context do
      transfer =
        transfer!(context, "-230.00", ~D[2027-02-05], %{
          creditor_name: "Acme Mobile",
          remittance_information_unstructured: Enum.map_join(context.invoices, " ", & &1.invoice_identifier)
        })

      match!(context)
      for invoice <- context.invoices, do: assert(linked(invoice, context) == [transfer.id])
    end

    test "is linked to those its title names, by the seller's name alone", context do
      open = invoice!(context, "-40.00", ~D[2027-02-02])
      title = Enum.map_join(context.invoices, ", ", & &1.invoice_identifier)

      transfer =
        transfer!(context, "-230.00", ~D[2027-02-05], %{
          creditor_name: "Acme Mobile",
          remittance_information_unstructured: title
        })

      match!(context)

      for invoice <- context.invoices, do: assert(linked(invoice, context) == [transfer.id])
      assert linked(open, context) == []
    end

    test "is left, as the other one is, when the rule for costs finds a payment of one of them",
         context do
      since = DateTime.shift(DateTime.utc_now(), hour: -25)

      seller = %{
        seller: "Globex Cloud Inc.",
        seller_display_name: "Globex Cloud",
        inserted_at: since
      }

      to_seller = %{creditor_name: "GLOBEX CLOUD GLOBEX.COM", inserted_at: since}

      [first, second] =
        for {amount, number} <- [{"-75.00", "GC/1101/2027"}, {"-310.00", "GC/1102/2027"}],
            do:
              invoice!(
                context,
                amount,
                ~D[2027-02-10],
                Map.put(seller, :invoice_identifier, number)
              )

      single = transfer!(context, "-75.00", ~D[2027-02-12], to_seller)
      matcher = InvoiceMatching.matcher_scope(context.organization_id)
      judge = fn -> InvoiceMatching.judge_pair(CostInvoice, first.id, single.id, matcher) end

      # The rule finds the pair, not the score.
      scored = Ash.load!(first, :effective_amount, scope: matcher)
      [{_single, score}] = InvoiceMatching.score_and_sort_transactions(scored, [single])
      refute RegressionPredictor.confident_match?(score)
      assert judge.() == :certain

      joint =
        transfer!(context, "-385.00", ~D[2027-02-12], %{
          creditor_name: "Globex Cloud",
          remittance_information_unstructured: "GC/1101/2027, GC/1102/2027"
        })

      assert judge.() == {:uncertain, :rival}
      match!(context)

      assert Enum.map([first, second], &linked(&1, context)) == [[], []]
      assert ids([single, joint]) -- pending(context) == []
    end
  end

  describe "instalments that name the invoice" do
    setup context do
      %{
        invoice: invoice!(context, "-900.00", ~D[2027-02-05], %{invoice_identifier: "FV 7/02/2027"})
      }
    end

    test "are linked once they pay all of it", context do
      first = instalment!(context, "-600.00", ~D[2027-02-10], "Acme Mobile")
      match!(context)
      assert linked(context.invoice, context) == []

      second = instalment!(context, "-300.00", ~D[2027-03-10], "Acme Mobile")
      match!(context)
      assert linked(context.invoice, context) == ids([first, second])

      assert %{transaction_match: %{source: :joint_payment}} =
               Ash.load!(context.invoice, [transaction_match: %{transaction_id: second.id}], scope: context.scope)
    end

    test "are linked all or none when one of them was settled meanwhile", context do
      transfers =
        [first, second] =
        for amount <- ["-600.00", "-300.00"],
            do: instalment!(context, amount, ~D[2027-02-10], "Acme Mobile")

      matcher = InvoiceMatching.matcher_scope(context.organization_id)
      judged = Ash.load!(context.invoice, :effective_amount, scope: matcher)
      other = invoice!(context, "-300.00", ~D[2027-02-06])
      Invoicing.connect_cost_invoice_transactions!(other, [second.id], scope: context.scope)

      assert InvoiceMatching.link_unsettled(transfers, [judged], %{source: :auto_match}, matcher) ==
               {:ok, :settled}

      assert linked(context.invoice, context) == []
      assert first.id in pending(context)
    end

    test "are left when they might pay an invoice that cannot be judged", context do
      for amount <- ["-600.00", "-300.00"],
          do: instalment!(context, amount, ~D[2027-02-10], "Acme Mobile")

      # There is no exchange rate for its currency.
      invoice!(context, "-1.00", ~D[2027-02-05], %{amount: Money.new!("KZT", "-100.00")})

      assert {:error, %InvoiceMatching.PassError{count: 1}} =
               context.organization_id
               |> InvoiceMatching.matcher_scope()
               |> InvoiceMatching.match_cost_invoices()

      assert linked(context.invoice, context) == []
    end

    for {kind, amount, title} <- [
          {"by a number that may be a date", Money.new!(:PLN, "-100.00"), "Rata, 7/02/2027"},
          {"in another currency", Money.new!(:EUR, "-50.00"), "Rata, FV 7/02/2027"}
        ] do
      test "are left when one more transfer names it #{kind}", context do
        for amount <- ["-600.00", "-300.00"],
            do: instalment!(context, amount, ~D[2027-02-10], "Acme Mobile")

        transfer!(context, "-1.00", ~D[2027-02-12], %{
          creditor_name: "Acme Mobile",
          amount: unquote(Macro.escape(amount)),
          remittance_information_unstructured: unquote(title)
        })

        assert_left(context)
      end
    end

    test "are left, as the other one is, when one transfer of as much may name it too", context do
      for amount <- ["-600.00", "-300.00"],
          do: instalment!(context, amount, ~D[2027-02-05], "Acme Mobile")

      transfer!(context, "-900.00", ~D[2027-02-05], %{
        creditor_name: "Acme Mobile Sp. z o.o.",
        remittance_information_unstructured: "Rata, 7/02/2027"
      })

      assert_left(context)
    end

    test "are left when the title of one names another invoice too", context do
      instalment!(context, "-600.00", ~D[2027-02-10], "Acme Mobile")

      transfer!(context, "-300.00", ~D[2027-02-11], %{
        creditor_name: "Acme Mobile",
        remittance_information_unstructured: "FV 7/02/2027, FV 8/02/2027"
      })

      assert_left(context)
    end

    for {number, title} <- [{"FV 100", "Faktura 100,00 PLN"}, {"3/2027", "Abonament 03/2027"}] do
      test "are not payments titled \"#{title}\" for the invoice #{number}", context do
        invoice =
          invoice!(context, "-200.00", ~D[2027-02-06], %{invoice_identifier: unquote(number)})

        for day <- [~D[2027-02-10], ~D[2027-02-11]] do
          transfer!(context, "-100.00", day, %{
            creditor_name: "Acme Mobile",
            remittance_information_unstructured: unquote(title)
          })
        end

        match!(context)
        assert linked(invoice, context) == []
      end
    end

    test "are not completed by a payment of another seller's invoice of that number", context do
      instalment!(context, "-600.00", ~D[2027-02-10], "Acme Mobile")
      instalment!(context, "-300.00", ~D[2027-02-11], "Jan Kowalski")
      assert_left(context)
    end
  end

  describe "a transfer for several sales invoices" do
    setup context do
      invoices = for net <- ["100.00", "200.00"], do: sales_invoice!(context, net)
      title = Enum.map_join(invoices, ", ", & &1.invoice_number)

      %{invoices: invoices, transfer: incoming!(context, "369.00", title)}
    end

    test "pays each its own amount, and an undone link frees just that", context do
      %{invoices: [first, second] = invoices, transfer: transfer} = context
      match_sales!(context)

      assert Enum.map(invoices, &parts(&1, context)) ==
               [%{transfer.id => pln("123.00")}, %{transfer.id => pln("246.00")}]

      Invoicing.disconnect_sales_invoice_transactions!(first, [transfer.id], scope: context.scope)

      assert state(first, context) == {:pending, pln("123.00")}
      assert state(second, context) == {:matched, pln("0.00")}
      assert left(transfer, context) == pln("123.00")
    end

    test "is left when they are for clients of one name in two countries", context do
      for {invoice, tax_id} <- Enum.zip(context.invoices, ["DE123456789", "ATU12345678"]),
          do: Ash.Seed.update!(invoice, %{buyer_id: tax_id})

      match_sales!(context)
      assert Enum.map(context.invoices, &parts(&1, context)) == [%{}, %{}]
    end

    test "is linked when both have one foreign tax ID, however it is written", context do
      for {invoice, tax_id} <- Enum.zip(context.invoices, ["DE123456789", "de 123-456-789"]),
          do: Ash.Seed.update!(invoice, %{buyer_id: tax_id})

      match_sales!(context)
      refute context.transfer.id in pending(context)
    end

    test "pays what is still owed on a partly paid one", context do
      %{invoices: [first, second], transfer: transfer} = context
      earlier = incoming!(context, "46.00", "Payment")
      Invoicing.connect_sales_invoice_transactions!(second, [earlier.id], scope: context.scope)

      match_sales!(context)
      assert parts(first, context) == %{}

      transfer = Ash.Seed.update!(transfer, %{amount: pln("323.00")})
      match_sales!(context)

      assert parts(first, context) == %{transfer.id => pln("123.00")}

      assert parts(second, context) == %{
               earlier.id => pln("46.00"),
               transfer.id => pln("200.00")
             }
    end

    test "is judged by what is left of it after a refund", context do
      %{invoices: invoices, transfer: transfer} = context
      transfer = Ash.Seed.update!(transfer, %{amount: pln("400.00")})
      mistaken = sales_invoice!(context, "300.00")

      Invoicing.connect_sales_invoice_transactions!(mistaken, [transfer.id], scope: context.scope)

      refund = transfer!(context, "-31.00", ~D[2027-02-20], %{creditor_name: "Client Sp. z o.o."})
      Finances.connect_transaction_refund!(refund, transfer.id, scope: context.scope)

      Invoicing.disconnect_sales_invoice_transactions!(mistaken, [transfer.id], scope: context.scope)

      match_sales!(context)

      assert Enum.map(invoices, &parts(&1, context)) ==
               [%{transfer.id => pln("123.00")}, %{transfer.id => pln("246.00")}]

      assert left(transfer, context) == pln("0.00")
    end

    test "states also a part as small as a bank fee", context do
      invoices = [large, small] = for net <- ["1000.00", "4.00"], do: sales_invoice!(context, net)
      transfer = incoming!(context, "1234.92", "Payment")
      matcher = InvoiceMatching.matcher_scope(context.organization_id)
      judged = Ash.load!(invoices, :outstanding_amount, scope: matcher)

      assert InvoiceMatching.link_unsettled(transfer, judged, %{source: :joint_payment}, matcher) ==
               {:ok, :linked}

      assert parts(large, context) == %{transfer.id => pln("1230.00")}
      assert parts(small, context) == %{transfer.id => pln("4.92")}
    end

    test "is left, as the other one is, when another transfer pays one of them as surely",
         context do
      %{invoices: [first, second], transfer: transfer} = context
      single = incoming!(context, "123.00", first.invoice_number)
      match_sales!(context)

      assert Enum.map([first, second], &parts(&1, context)) == [%{}, %{}]
      assert ids([transfer, single]) -- pending(context) == []

      matcher = InvoiceMatching.matcher_scope(context.organization_id)

      assert InvoiceMatching.judge_pair(SalesInvoice, first.id, single.id, matcher) ==
               {:uncertain, :rival}

      assert InvoiceMatching.judge_joint_pair(SalesInvoice, first.id, transfer.id, matcher) ==
               %{invoice: {:uncertain, :sum_differs}, transfer: {:uncertain, :rival}}
    end

    test "is left when it may be what a seller gives back", context do
      %{invoices: [first, second], transfer: transfer} = context
      seller = %{seller: "Client Sp. z o.o.", seller_display_name: "Client", invoice_type: :kor}
      correction = invoice!(context, "369.00", ~D[2027-02-10], seller)
      matcher = InvoiceMatching.matcher_scope(context.organization_id)

      judge = fn ->
        InvoiceMatching.judge_joint_pair(SalesInvoice, first.id, transfer.id, matcher).transfer
      end

      match_sales!(context)
      assert Enum.map([first, second], &parts(&1, context)) == [%{}, %{}]
      assert judge.() == {:uncertain, :possible_refund}

      # The seller owes another amount.
      Ash.Seed.update!(correction, %{amount: pln("368.00")})
      assert judge.() == :certain
      match_sales!(context)
      assert parts(first, context) == %{transfer.id => pln("123.00")}
    end

    test "holds back no single transfer when it was booked before the rule started", context do
      %{invoices: [first, _second], transfer: transfer} = context
      Ash.Seed.update!(transfer, %{booking_date: ~D[2026-12-28], value_date: ~D[2026-12-28]})

      for invoice <- context.invoices,
          do: Ash.Seed.update!(invoice, %{issue_date: ~D[2027-01-20]})

      single = incoming!(context, "123.00", first.invoice_number, ~D[2027-01-21])
      match_sales!(context)

      assert parts(first, context) == %{single.id => pln("123.00")}
      assert transfer.id in pending(context)
    end

    test "is left when another transfer names the same invoices", context do
      %{invoices: invoices, transfer: transfer} = context
      twin = incoming!(context, "369.00", transfer.remittance_information_unstructured)
      match_sales!(context)

      assert Enum.map(invoices, &parts(&1, context)) == [%{}, %{}]
      assert ids([transfer, twin]) -- pending(context) == []
    end
  end

  describe "several transfers for a sales invoice" do
    setup context do
      invoice = sales_invoice!(context, "1000.00")

      %{
        invoice: invoice,
        instalments:
          for(
            amount <- ["1000.00", "230.00"],
            do: incoming!(context, amount, "Rata, #{invoice.invoice_number}")
          )
      }
    end

    test "pay a part each, and undoing one leaves the right rest", context do
      %{invoice: invoice, instalments: [first, second]} = context
      match_sales!(context)

      assert parts(invoice, context) == %{
               first.id => pln("1000.00"),
               second.id => pln("230.00")
             }

      Invoicing.disconnect_sales_invoice_transactions!(invoice, [second.id], scope: context.scope)
      assert state(invoice, context) == {:pending, pln("230.00")}
      assert left(second, context) == pln("230.00")
    end

    test "close the rest of a partly paid one", context do
      %{invoice: invoice, instalments: [first, second]} = context
      earlier = incoming!(context, "500.00", "Payment")
      Invoicing.connect_sales_invoice_transactions!(invoice, [earlier.id], scope: context.scope)
      Ash.Seed.update!(first, %{amount: pln("500.00")})
      match_sales!(context)

      assert parts(invoice, context) == %{
               earlier.id => pln("500.00"),
               first.id => pln("500.00"),
               second.id => pln("230.00")
             }
    end
  end

  @tag :unnamed_groups
  test "payments since a sales invoice that is still paid only in part are left for a person",
       context do
    previous = sales_invoice!(context, "1000.00", %{issue_date: ~D[2027-01-05]})
    paid = incoming!(context, "492.00", "Payment", ~D[2027-01-06])
    Invoicing.connect_sales_invoice_transactions!(previous, [paid.id], scope: context.scope)

    # As much as is left of the previous one.
    next =
      sales_invoice!(context, "600.00", %{issue_date: ~D[2027-02-10], due_date: ~D[2027-02-24]})

    transfers =
      for {amount, day} <- [{"300.00", ~D[2027-01-20]}, {"438.00", ~D[2027-02-01]}],
          do: incoming!(context, amount, "Payment", day)

    match_sales!(context)
    assert parts(next, context) == %{}
    assert ids(transfers) -- pending(context) == []
  end

  for {kind, reason} <- [
        {:pro_forma, "a pro forma asks for as much"},
        {:advance, "an advance invoice asks for as much"},
        {:expected, "as much is left of an expected payment"}
      ] do
    @tag :unnamed_groups
    test "a transfer that names no sales invoice is left when #{reason}", context do
      previous = sales_invoice!(context, "50.00", %{issue_date: ~D[2027-01-05]})
      paid = incoming!(context, "61.50", "Payment", ~D[2027-01-06])
      Invoicing.connect_sales_invoice_transactions!(previous, [paid.id], scope: context.scope)

      invoices = for net <- ["100.00", "200.00"], do: sales_invoice!(context, net)
      asked!(unquote(kind), context)
      transfer = incoming!(context, "369.00", "Payment")
      match_sales!(context)

      assert Enum.map(invoices, &parts(&1, context)) == [%{}, %{}]
      assert transfer.id in pending(context)
    end
  end

  @tag :unnamed_groups
  test "payments since the previous sales invoice are left when together they may be an expected one",
       context do
    previous = sales_invoice!(context, "50.00", %{issue_date: ~D[2027-01-05]})
    paid = incoming!(context, "61.50", "Payment", ~D[2027-01-06])
    Invoicing.connect_sales_invoice_transactions!(previous, [paid.id], scope: context.scope)
    invoice = sales_invoice!(context, "300.00", %{currency: "EUR"})

    for {amount, day} <- [{"200.00", ~D[2027-01-20]}, {"169.00", ~D[2027-02-01]}] do
      transfer = incoming!(context, amount, "Payment", day)
      Ash.Seed.update!(transfer, %{amount: Money.new!(:EUR, amount)})
    end

    # A bank on the way took its fee.
    expected =
      expected!(context, Money.new!(:EUR, "379.00"), nil, %{
        counterparty_name: "Client Sp. z o.o."
      })

    match_sales!(context)
    assert parts(invoice, context) == %{}

    # Nothing else keeps them from being linked.
    Ash.destroy!(expected, scope: context.scope)
    match_sales!(context)
    assert map_size(parts(invoice, context)) == 2
  end

  @tag :unnamed_groups
  test "a transfer that names no sales invoice is left when its title has another purpose",
       context do
    previous = sales_invoice!(context, "50.00", %{issue_date: ~D[2027-01-05]})
    paid = incoming!(context, "61.50", "Payment", ~D[2027-01-06])
    Invoicing.connect_sales_invoice_transactions!(previous, [paid.id], scope: context.scope)

    for net <- ["100.00", "200.00"], do: sales_invoice!(context, net)
    transfer = incoming!(context, "369.00", "Kaucja za sprzęt")
    match_sales!(context)

    assert transfer.id in pending(context)
  end

  @tag :unnamed_groups
  test "a partly paid sales invoice is left when no title names it", context do
    # A person linked the client's previous invoice, so who pays for the client is known.
    previous = sales_invoice!(context, "50.00", %{issue_date: ~D[2027-01-05]})
    paid = incoming!(context, "61.50", "Payment", ~D[2027-01-06])
    Invoicing.connect_sales_invoice_transactions!(previous, [paid.id], scope: context.scope)

    [first, second] = for net <- ["100.00", "200.00"], do: sales_invoice!(context, net)
    earlier = incoming!(context, "46.00", "Payment")
    Invoicing.connect_sales_invoice_transactions!(second, [earlier.id], scope: context.scope)

    transfer = incoming!(context, "323.00", "Payment")
    match_sales!(context)

    assert parts(first, context) == %{}
    assert transfer.id in pending(context)
  end

  test "an invoice that a waiting collective transfer names is left for a person", context do
    context.organization_id
    |> Core.get_organization!(scope: context.scope)
    |> Ash.Seed.update!(%{nip: "1234563218"})

    numbers = ["1234563218-20270104-6310EC800000-DA", "1234563218-20270105-62EAFD400000-B3"]

    invoices =
      for {net, number} <- Enum.zip(["100.00", "200.00"], numbers),
          do: sales_invoice!(context, net, %{ksef_number: number})

    # It pays less than the invoices it names, so a person decides about it.
    collective = incoming!(context, "300.00", Enum.join(numbers, " "))
    other = incoming!(context, "369.00", Enum.map_join(invoices, ", ", & &1.invoice_number))
    match_sales!(context)

    assert Enum.map(invoices, &parts(&1, context)) == [%{}, %{}]
    assert ids([collective, other]) -- pending(context) == []
  end

  test "a pass makes as many queries for many invoices as for a few", context do
    seed! = fn count ->
      for number <- 1..count do
        invoice!(context, "-#{100 + number}.00", ~D[2027-02-01])
        transfer!(context, "-#{500 + number}.00", ~D[2027-02-05])
      end
    end

    seed!.(2)
    few = query_count(fn -> match!(context) end)
    seed!.(20)

    assert query_count(fn -> match!(context) end) == few
  end

  defp query_count(fun) do
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(handler, [:firmowid, :repo, :query], &__MODULE__.count_query/4, self())

    fun.()
    :telemetry.detach(handler)
    Process.delete(:query_count)
  end

  @doc false
  def count_query(_event, _measurements, _metadata, test) do
    if self() == test, do: Process.put(:query_count, Process.get(:query_count, 0) + 1)
  end

  defp two_invoices(context),
    do: %{invoices: for(amount <- ["-200.00", "-30.00"], do: invoice!(context, amount, ~D[2027-02-01]))}

  defp never_invoiced!(:team_account, transfer, context) do
    account = "PL61109010140000071219812874"
    Ash.Seed.update!(context.scope.actor.member, %{bank_account_number: account})
    Ash.Seed.update!(transfer, %{creditor_account: account})
  end

  defp never_invoiced!(:paid_salary, _transfer, context),
    do: context |> transfer!("-20.00", ~D[2026-12-10]) |> Ash.Seed.update!(%{salary_month: ~D[2026-11-01]})

  defp never_invoiced!(:title, transfer, _context),
    do: Ash.Seed.update!(transfer, %{remittance_information_unstructured: "Wynagrodzenie za styczeń"})

  defp never_invoiced!(:zus, transfer, _context),
    do: Ash.Seed.update!(transfer, %{creditor_account: "12600000020261234567890123"})

  defp never_invoiced!(:own_account, transfer, context),
    do: Ash.Seed.update!(transfer, %{creditor_account: context.account.iban})

  defp never_invoiced!(:expected, transfer, context) do
    Finances.create_expected_transaction!(
      %{date: ~D[2027-01-10], amount: transfer.amount, description: "Zwrot kosztów"},
      scope: context.scope
    )
  end

  defp never_invoiced!(:assigned, transfer, _context), do: Ash.Seed.update!(transfer, %{salary_month: ~D[2026-12-01]})

  defp never_invoiced!(:skipped, transfer, _context), do: Ash.Seed.update!(transfer, %{skip_invoicing: true})

  # Another seller's invoice and its certain payment.
  defp other_pair!(context) do
    invoice =
      invoice!(context, "-75.00", ~D[2027-02-05], %{
        seller: "Other Sp. z o.o.",
        seller_display_name: "Other",
        invoice_identifier: "FV 9/02/2027"
      })

    transfer =
      transfer!(context, "-75.00", ~D[2027-02-05], %{
        creditor_name: "Other Sp. z o.o.",
        remittance_information_unstructured: "FV 9/02/2027"
      })

    {invoice, transfer}
  end

  defp asked!(:pro_forma, context) do
    Ash.Seed.seed!(ProFormaInvoice, %{
      number: "PRO/1",
      invoice_type: :poland,
      issue_date: ~D[2027-02-01],
      due_date: ~D[2027-02-15],
      currency: "PLN",
      amount: pln("369.00"),
      buyer_type: :company,
      buyer_full_name: "Client Sp. z o.o.",
      items: [],
      organization_id: context.organization_id
    })
  end

  defp asked!(:advance, context), do: sales_invoice!(context, "300.00", %{ksef_invoice_kind: :advance})

  defp asked!(:expected, context) do
    expected =
      Finances.create_expected_transaction!(
        %{
          date: ~D[2027-01-10],
          amount: pln("500.00"),
          description: "Payment",
          counterparty_name: "Client Sp. z o.o."
        },
        scope: context.scope
      )

    part = incoming!(context, "131.00", "Payment", ~D[2027-01-10])

    Ash.Seed.seed!(Fulfilment, %{
      expected_transaction_id: expected.id,
      transaction_id: part.id,
      organization_id: context.organization_id
    })
  end

  # An expected payment, and a transfer that paid a part of it.
  defp expected!(context, amount, paid, attrs \\ %{}) do
    expected =
      %{date: ~D[2027-01-10], amount: amount, description: "Zwrot kosztów"}
      |> Map.merge(attrs)
      |> Finances.create_expected_transaction!(scope: context.scope)

    if paid do
      part = transfer!(context, paid, ~D[2027-01-10], %{creditor_name: "Jan Kowalski"})

      Ash.Seed.seed!(Fulfilment, %{
        expected_transaction_id: expected.id,
        transaction_id: part.id,
        organization_id: context.organization_id
      })
    end

    expected
  end

  defp instalment!(context, amount, day, recipient) do
    transfer!(context, amount, day, %{
      creditor_name: recipient,
      remittance_information_unstructured: "Rata, FV 7/02/2027"
    })
  end

  defp assert_left(context) do
    match!(context)
    assert linked(context.invoice, context) == []
  end

  defp match!(context) do
    assert context.organization_id
           |> InvoiceMatching.matcher_scope()
           |> InvoiceMatching.match_cost_invoices() == :ok
  end

  defp linked(invoice, context) do
    invoice.id
    |> Invoicing.get_cost_invoice!(load: [:transactions], scope: context.scope)
    |> Map.fetch!(:transactions)
    |> ids()
  end

  defp pending(context), do: context.scope |> InvoiceMatching.list_pending_transactions() |> ids()

  defp ids(records), do: records |> Enum.map(& &1.id) |> Enum.sort()

  defp invoice!(context, amount, day, attrs \\ %{}) do
    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(
        %{
          seller: "Acme Mobile Sp. z o.o.",
          seller_display_name: "Acme Mobile",
          invoice_identifier: "AM/#{System.unique_integer([:positive])}/#{day.month}",
          sale_date: day,
          issue_date: day,
          due_date: day,
          amount: Money.new!(:PLN, amount),
          organization_id: context.organization_id
        },
        attrs
      )
    )
  end

  defp transfer!(context, amount, day, attrs \\ %{}) do
    unique = System.unique_integer([:positive])

    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          transaction_id: "TX-JOINT-#{unique}",
          internal_transaction_id: "INT-TX-JOINT-#{unique}",
          creditor_name: @recipient,
          debtor_name: "Firmowid Sp. z o.o.",
          amount: Money.new!(:PLN, amount),
          booking_date: day,
          value_date: day,
          remittance_information_unstructured: "Card payment",
          bank_account_id: context.account.id,
          organization_id: context.organization_id
        },
        attrs
      )
    )
  end

  defp match_sales!(context) do
    assert context.organization_id
           |> InvoiceMatching.matcher_scope()
           |> InvoiceMatching.match_sales_invoices() == :ok
  end

  # How much of each transfer pays the invoice.
  defp parts(invoice, context) do
    invoice.id
    |> Invoicing.get_sales_invoice!(load: [:transactions_join_assoc], scope: context.scope)
    |> Map.fetch!(:transactions_join_assoc)
    |> Map.new(&{&1.transaction_id, &1.amount && Money.round(&1.amount)})
  end

  defp state(invoice, context) do
    invoice =
      Invoicing.get_sales_invoice!(invoice.id,
        load: [:reconciliation_status, :outstanding_amount],
        scope: context.scope
      )

    {invoice.reconciliation_status, Money.round(invoice.outstanding_amount)}
  end

  defp left(transfer, context) do
    transfer.id
    |> Finances.get_transaction!(load: [:unassigned_amount], scope: context.scope)
    |> Map.fetch!(:unassigned_amount)
    |> Money.round()
  end

  defp pln(amount), do: Money.new!(:PLN, amount)

  defp incoming!(context, amount, title, day \\ ~D[2027-02-15]) do
    transfer!(context, amount, day, %{
      creditor_name: "Firmowid Sp. z o.o.",
      debtor_name: "Client Sp. z o.o.",
      remittance_information_unstructured: title
    })
  end

  defp sales_invoice!(context, net, attrs \\ %{}) do
    number = System.unique_integer([:positive])

    seed_sales_invoice!(
      Map.merge(
        %{
          invoice_number: "FV/#{number}/2027",
          issue_date: ~D[2027-02-10],
          sale_date: ~D[2027-02-10],
          due_date: ~D[2027-02-24],
          currency: "PLN",
          invoice_type: :poland,
          ksef_invoice_kind: :vat,
          payment_method: :transfer,
          buyer_full_name: "Client Sp. z o.o.",
          locked_at: DateTime.utc_now(:second),
          sales_invoice_items: [
            %{
              name: "Service",
              quantity: Decimal.new(1),
              unit: "szt.",
              unit_price: Decimal.new(net),
              vat_rate: "23"
            }
          ]
        },
        attrs
      ),
      scope: context.scope
    )
  end
end
