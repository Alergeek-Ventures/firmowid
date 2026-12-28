defmodule Firmowid.Invoicing.Matching.OnlyFittingTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Core
  alias Firmowid.Events
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.OnlyFitting
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Repo
  alias Firmowid.Scope

  setup do
    admin = admin_fixture()
    tenant = admin.member.organization_id

    %{
      tenant: tenant,
      account_id: bank_account_fixture!(admin).id,
      admin: Scope.new!(admin, tenant),
      matcher: InvoiceMatching.matcher_scope(tenant)
    }
  end

  describe "a cost paid at once" do
    test "is linked, and the link tells it is not the score's", context do
      invoice = cost!(context, %{})
      payment = charge!(context, %{})

      assert judge(invoice, payment, context) == :certain
      link(context)
      assert linked(invoice, context) == [payment.id]

      assert [%{metadata: %{"source" => "only_fitting", "confidence_score" => score}}] =
               Events.list_events!(
                 %{
                   record_ids: [invoice.id],
                   resource: CostInvoice,
                   actions: [:connect_transactions]
                 },
                 scope: context.admin
               )

      assert score < 0.9989

      assert %{transaction_match: %{source: :only_fitting}} =
               Ash.load!(invoice, [transaction_match: %{transaction_id: payment.id}], scope: context.admin)
    end

    test "is known by the name of its seller, not by a word that many names have", context do
      gateway = %{
        creditor_name: "PayPro S.A.",
        remittance_information_unstructured: "BLIK, www.globex.pl"
      }

      expected = [
        {"Globex Cloud", %{creditor_name: "GLOBEX_WORKSPACE Warsaw"}, :certain},
        {"Media Globex Sp. z o.o.", %{creditor_name: "GLOBEX* 1234 Dublin"}, :certain},
        {"Cloud Nine Hosting", %{creditor_name: "CLOUD NINE HOSTING LTD"}, :certain},
        {"Cloud Nine Hosting", %{creditor_name: "MICROSOFT CLOUD SERVICES"}, {:uncertain, :score}},
        {"Media Markt", %{creditor_name: "MEDIA EXPERT"}, {:uncertain, :score}},
        {"Globex Cloud", %{creditor_name: "PAYPAL *GLOBEX"}, :certain},
        {"Globex Cloud", %{creditor_name: "GLOBEXMARKT WARSAW"}, {:uncertain, :score}},
        # Another company's name may have the word as well, though not at its start.
        {"Globex Cloud", %{creditor_name: "INITECH GLOBEX WARSAW"}, {:uncertain, :score}},
        {"Media Globex", %{creditor_name: "MEDIA INITECH"}, {:uncertain, :score}},
        {"Warszawa Globex", %{creditor_name: "INITECH WARSZAWA"}, {:uncertain, :score}},
        {"Piotr Kowalski", %{creditor_name: "Piotr Kowalczyk"}, {:uncertain, :score}},
        {"Acme", %{creditor_name: "ACME WARSAW"}, {:uncertain, :score}},
        # The title tells the seller only when the bank does not know whom it paid.
        {"Globex Cloud", gateway, :certain},
        {"Globex Cloud", %{gateway | creditor_name: "N/A"}, :certain},
        {"Globex Cloud", %{gateway | creditor_name: nil}, :certain},
        {"Globex Cloud", %{gateway | creditor_name: "Initech S.A."}, {:uncertain, :score}},
        {"Globex Nova", gateway, {:uncertain, :score}},
        {"Globex Nova", %{gateway | remittance_information_unstructured: "BLIK Globex Nova"}, :certain},
        {"Astra", %{gateway | remittance_information_unstructured: "BLIK astra.pl"}, {:uncertain, :score}}
      ]

      judged =
        for {seller, named, _judgement} <- expected do
          undone(fn ->
            invoice =
              cost!(context, %{
                amount: Money.new!("PLN", "-75"),
                seller: seller,
                seller_display_name: seller
              })

            {seller, named, judge(invoice, charge!(context, named), context)}
          end)
        end

      assert judged -- expected == []
    end

    test "is left for a person when the payment does not say it is the invoice's", context do
      invoice = cost!(context, %{})

      for other <- [
            %{amount: Money.new!("USD", "-20.01")},
            # Another currency without the amount charged.
            %{remittance_information_unstructured: "Card 1234 75.00 PLN"},
            # The amount charged without its cents, apart from its currency or with another one debited.
            %{remittance_information_unstructured: "Card 1234 20 USD 3.7500"},
            %{remittance_information_unstructured: "20.00 PLN fee, card USD 1234"},
            %{amount: Money.new!("PLN", "-65.00")},
            # Last month's charge, and one long after the invoice.
            %{booking_date: ~D[2027-01-08]},
            %{booking_date: ~D[2027-01-15]}
          ] do
        assert undone(fn -> judge(invoice, charge!(context, other), context) end) ==
                 {:uncertain, :score}
      end
    end

    test "is left for a person when the title tells of what is no invoice yet", context do
      invoice = cost!(context, %{})

      for {word, judgement} <- [
            {"PROFORMA", {:uncertain, :score}},
            {"PROFORME", {:uncertain, :score}},
            {"pro-forma", {:uncertain, :score}},
            {"Pro formy", {:uncertain, :score}},
            {"Advance payment", {:uncertain, :score}},
            {"Deposit", {:uncertain, :score}},
            {"prepayment", {:uncertain, :score}},
            {"Prepaid", {:uncertain, :score}},
            {"przedpłata", {:uncertain, :score}},
            {"PRZEDPLATY", {:uncertain, :score}},
            {"zaliczka", {:uncertain, :score}},
            {"Zaliczkę", {:uncertain, :score}},
            {"kaucja", {:uncertain, :score}},
            {"KAUCJI", {:uncertain, :score}},
            {"zadatek", {:uncertain, :score}},
            {"zadatku", {:uncertain, :score}},
            {"Order 77", {:uncertain, :score}},
            {"Advanced plan", :certain},
            {"Performance", :certain}
          ] do
        title = %{remittance_information_unstructured: "#{word} 20.00 USD 3.7500"}
        judged = undone(fn -> judge(invoice, charge!(context, title), context) end)
        assert {word, judged} == {word, judgement}
      end
    end

    test "is left for a person until both halves have been there for a day", context do
      for {invoice, payment, judgement} <- [
            {24, 24, :certain},
            {23, 24, {:uncertain, :just_arrived}},
            {24, 23, {:uncertain, :just_arrived}}
          ] do
        judged =
          undone(fn ->
            invoice = cost!(context, %{inserted_at: hours_ago(invoice)})
            judge(invoice, charge!(context, %{inserted_at: hours_ago(payment)}), context)
          end)

        assert judged == judgement
      end
    end

    test "takes no later payment when the invoice says it was paid in full, and none when in part or in cash",
         context do
      whole = %{paid_before_issue: Decimal.new(20), payment_method: :card}
      issued = ~D[2027-01-10]

      for {paid, days_after_issue, judgement} <- [
            {%{paid_before_issue: Decimal.new(0), payment_method: :bank_transfer}, 4, :certain},
            {%{paid_before_issue: Decimal.new(0)}, -2, {:uncertain, :score}},
            {whole, -2, :certain},
            {%{whole | payment_method: nil}, 3, :certain},
            {whole, 4, {:uncertain, :score}},
            {whole, 5, {:uncertain, :score}},
            {%{paid_before_issue: Decimal.new(5)}, 2, {:uncertain, :paid_otherwise}},
            {%{payment_method: :cash}, 2, {:uncertain, :paid_otherwise}},
            {%{whole | payment_method: :cash}, -2, {:uncertain, :paid_otherwise}}
          ] do
        judged =
          undone(fn ->
            payment = charge!(context, %{booking_date: Date.add(issued, days_after_issue)})
            judge(cost!(context, paid), payment, context)
          end)

        assert {paid, days_after_issue, judged} == {paid, days_after_issue, judgement}
      end
    end

    test "is left for a person when people link the seller's invoices to payments of another time",
         context do
      invoice = cost!(context, %{seller_nip: "1234563218"})
      payment = charge!(context, %{})

      in_arrears = fn attrs, link ->
        issued = ~D[2026-11-10]
        earlier = cost!(context, Map.put(attrs, :issue_date, issued))
        link.(earlier, [charge!(context, %{booking_date: Date.add(issued, 20)}).id])
      end

      person = &Invoicing.connect_cost_invoice_transactions!(&1, &2, scope: context.admin)

      model = fn invoice, [payment_id] ->
        match = %{source: :auto_match, confidence_score: 0.999}

        {:ok, _invoices} =
          Invoicing.connect_transaction_to_invoices(
            payment_id,
            [{:cost, invoice.id}],
            context.matcher,
            match
          )
      end

      renamed = %{seller: "Initech", seller_display_name: "Initech", seller_nip: "1234563218"}

      for {attrs, link, judgement} <- [
            {%{}, person, {:uncertain, :other_habit}},
            {renamed, person, {:uncertain, :other_habit}},
            {%{renamed | seller_nip: "5260250274"}, person, :certain},
            {%{}, model, :certain}
          ] do
        judged =
          undone(fn ->
            in_arrears.(attrs, link)
            judge(invoice, payment, context)
          end)

        assert judged == judgement
      end
    end

    test "is left for a person when people link so under a shorter name of the seller", context do
      # Neither has a tax ID; the second pair is of a name with a Polish letter.
      for {seller, shorter, creditor} <- [
            {"Globex Cloud Inc.", "Globex", "GLOBEX CLOUD"},
            {"Żółtek Chmura", "ŻÓŁTEK", "ZOLTEK CHMURA"}
          ] do
        judged =
          undone(fn ->
            invoice =
              cost!(context, %{seller: seller, seller_display_name: seller, seller_nip: nil})

            payment = charge!(context, %{creditor_name: creditor})
            assert judge(invoice, payment, context) == :certain

            earlier =
              cost!(context, %{
                seller: shorter,
                seller_display_name: shorter,
                seller_nip: nil,
                issue_date: ~D[2026-11-10]
              })

            paid = charge!(context, %{booking_date: ~D[2026-11-30]})
            Invoicing.connect_cost_invoice_transactions!(earlier, [paid.id], scope: context.admin)
            judge(invoice, payment, context)
          end)

        assert {seller, judged} == {seller, {:uncertain, :other_habit}}
      end
    end

    test "is left for a person when the seller charged the same about that time again", context do
      invoice = cost!(context, %{})
      payment = charge!(context, %{})

      rivals = [
        fn -> charge!(context, %{booking_date: ~D[2027-01-19], skip_invoicing: true}) end,
        # Charged in the currency of the invoice from another account.
        fn ->
          charge!(context, %{
            amount: Money.new!("USD", "-20"),
            remittance_information_unstructured: "Card"
          })
        end,
        fn -> cost!(context, %{issue_date: ~D[2027-01-03], skip_invoicing: true}) end,
        fn -> cost!(context, %{due_date: nil}) end,
        fn -> cost!(context, %{issue_date: nil}) end,
        # With a fee on top of the amount in its title.
        fn -> charge!(context, %{amount: Money.new!("USD", "-20.01")}) end,
        fn -> charge!(context, %{amount: Money.new!("USD", "-25.00")}) end,
        # Nobody has a rate for these, so they may be of the same amount.
        fn -> charge!(context, %{amount: Money.new!("BGN", "-35"), skip_invoicing: true}) end,
        fn -> cost!(context, %{amount: Money.new!("BGN", "-35"), skip_invoicing: true}) end
      ]

      judgements =
        for {rival, index} <- Enum.with_index(rivals) do
          judged =
            undone(fn ->
              rival.()
              judge(invoice, payment, context)
            end)

          {index, judged}
        end

      assert Enum.reject(judgements, &match?({_, {:uncertain, :same_amount_nearby}}, &1)) == []

      # The invoice without a date is judged as well, since the pass asks about every one.
      undated = cost!(context, %{issue_date: nil, skip_invoicing: true})

      fitting =
        OnlyFitting.load(
          [Ash.load!(invoice, :effective_amount, scope: context.matcher)],
          [payment],
          context.matcher
        )

      assert OnlyFitting.judge(fitting, undated, payment) == {:uncertain, :score}
      Ash.Seed.update!(undated, %{amount: Money.new!("USD", "-900")})

      # Neither last month's subscription nor another seller or amount competes.
      charge!(context, %{booking_date: ~D[2026-12-12]})
      cost!(context, %{issue_date: ~D[2026-12-10]})
      cost!(context, %{seller: "Zenith Hurt", seller_display_name: "Zenith Hurt"})
      cost!(context, %{amount: Money.new!("USD", "-25.00")})
      assert judge(invoice, payment, context) == :certain
    end

    test "is left for a person when another payment names the seller in the same way", context do
      seller = "Media Consulting Partners Globex"
      seller = %{seller: seller, seller_display_name: seller}
      invoice = cost!(context, seller)
      payment = charge!(context, %{creditor_name: "MEDIA CONSULTING PARTNERS GLOBEX"})
      assert judge(invoice, payment, context) == :certain

      charge!(context, %{creditor_name: "CONSULTING 1234"})
      assert judge(invoice, payment, context) == {:uncertain, :same_amount_nearby}
    end

    test "is left for a person when it was booked before the rule started", context do
      invoice = cost!(context, %{issue_date: ~D[2026-12-28]})

      for {booked, judgement} <- [
            {~D[2026-12-28], {:uncertain, :score}},
            {~D[2026-12-29], :certain}
          ] do
        payment = fn -> charge!(context, %{booking_date: booked}) end
        assert undone(fn -> judge(invoice, payment.(), context) end) == judgement
      end
    end

    test "is no refund: that is only proposed, never linked", context do
      correction = cost!(context, %{invoice_type: :kor, amount: Money.new!("PLN", "75.00")})
      invoice = cost!(context, %{amount: Money.new!("PLN", "-75.00")})

      refund =
        charge!(context, %{
          amount: Money.new!("PLN", "75.00"),
          creditor_name: "Our Company",
          debtor_name: "GLOBEX CLOUD INC."
        })

      assert [{%{id: proposed_id}, _score}] =
               InvoiceMatching.get_potential_invoices_for_transaction(refund, context.admin)

      assert proposed_id == correction.id
      link(context)

      for cost <- [correction, invoice] do
        assert judge(cost, refund, context) == {:uncertain, :not_a_candidate}
        assert linked(cost, context) == []
      end
    end

    test "is not looked for among payments that settled something", context do
      invoice = cost!(context, %{})

      overpaid =
        charge!(context, %{
          creditor_name: "Our Company",
          debtor_name: "Buyer Software",
          amount: Money.new!("PLN", "75.00")
        })

      refund = charge!(context, %{refunded_transaction_id: overpaid.id})
      assert judge(invoice, refund, context) == {:uncertain, :not_a_candidate}

      # Another payment of that amount still competes with the settled one.
      payment = charge!(context, %{booking_date: ~D[2027-01-13]})
      assert judge(invoice, payment, context) == {:uncertain, :same_amount_nearby}
    end

    test "is left for a person when a payment the pass cannot convert may be the other half",
         context do
      invoice = cost!(context, %{})
      payment = charge!(context, %{})
      charge!(context, %{amount: Money.new!("BGN", "-35")})

      assert judge(invoice, payment, context) == {:uncertain, :same_amount_nearby}

      assert {:error, %InvoiceMatching.PassError{count: 1}} =
               InvoiceMatching.match_cost_invoices(context.matcher)

      assert linked(invoice, context) == []
    end

    test "is compared with what is near its own dates, not with all between two pairs", context do
      pairs =
        for issued <- [~D[2027-01-10], ~D[2029-01-10]] do
          invoice = cost!(context, %{issue_date: issued, due_date: issued})
          {invoice, charge!(context, %{booking_date: Date.add(issued, 2)})}
        end

      between = cost!(context, %{issue_date: ~D[2028-01-10]})
      paid_between = charge!(context, %{booking_date: ~D[2028-01-12]})

      {invoices, payments} = Enum.unzip(pairs)
      invoices = Ash.load!(invoices, [:effective_amount], scope: context.matcher)
      fitting = OnlyFitting.load(invoices, payments, context.matcher)

      assert length(fitting.invoices) == 2
      refute between.id in Enum.map(fitting.invoices, & &1.id)
      refute paid_between.id in Enum.map(fitting.transactions, & &1.id)
    end

    test "costs an invoice that cannot be judged only itself", context do
      invoice = cost!(context, %{})
      payment = charge!(context, %{})

      # Reading for the whole pass compares no names, so a bad one does not end the pass there.
      judged = Ash.load!(invoice, [:effective_amount], scope: context.matcher)

      unreadable = %{
        judged
        | id: Ash.UUID.generate(),
          seller: <<255>>,
          seller_display_name: <<255>>
      }

      fitting = OnlyFitting.load([unreadable, judged], [payment], context.matcher)
      assert OnlyFitting.judge(fitting, invoice, payment) == :certain

      # An invoice whose currency has no exchange rate, with a payment of its own in its dates.
      cost!(context, %{
        issue_date: ~D[2027-09-10],
        due_date: ~D[2027-09-10],
        amount: Money.new!("KZT", "-20.00")
      })

      charge!(context, %{
        booking_date: ~D[2027-09-12],
        remittance_information_unstructured: "20.00 KZT"
      })

      assert {:error, %InvoiceMatching.PassError{count: 1}} =
               InvoiceMatching.match_cost_invoices(context.matcher)

      assert linked(invoice, context) == [payment.id]
    end

    test "is not linked when the model is as sure the payment is for another invoice", context do
      by_rule =
        cost!(context, %{amount: Money.new!("PLN", "-100.00"), due_date: ~D[2027-01-30]})

      # For 99.90 and due on the day of the payment. The rule does not take "99.9" for that amount.
      by_model =
        cost!(context, %{amount: Money.new!("PLN", "-99.90"), due_date: ~D[2027-01-12]})

      payment =
        charge!(context, %{
          amount: by_rule.amount,
          creditor_name: "Globex Cloud",
          remittance_information_unstructured: "Card 1234 99.9 PLN"
        })

      assert_rivals([{by_rule, payment}, {by_model, payment}], context)

      # Each is certain without the other.
      assert skipped(by_model, fn -> judge(by_rule, payment, context) end) == :certain
      assert skipped(by_rule, fn -> judge(by_model, payment, context) end) == :certain
    end

    test "is not linked when the model is as sure another payment is for the invoice", context do
      invoice =
        cost!(context, %{amount: Money.new!("PLN", "-100.00"), due_date: ~D[2027-01-30]})

      by_rule =
        charge!(context, %{
          amount: invoice.amount,
          remittance_information_unstructured: "Card 1234"
        })

      by_model =
        charge!(context, %{
          amount: invoice.amount,
          creditor_name: "Globex Cloud",
          booking_date: ~D[2027-01-29],
          remittance_information_unstructured: "#{invoice.invoice_identifier} 100.00 PLN"
        })

      assert_rivals([{invoice, by_rule}, {invoice, by_model}], context)

      assert skipped(by_model, fn -> judge(invoice, by_rule, context) end) == :certain
      assert skipped(by_rule, fn -> judge(invoice, by_model, context) end) == :certain
    end

    test "still gives way to what a person refused and to a title naming another invoice",
         context do
      invoice = cost!(context, %{invoice_identifier: "FV 12/01/2027"})
      another = %{remittance_information_unstructured: "FV 13/01/2027 20.00 USD"}

      assert undone(fn -> judge(invoice, charge!(context, another), context) end) ==
               {:uncertain, :names_another_invoice}

      payment = charge!(context, %{})
      Core.snooze_inbox_item!(Refusals.inbox_id(invoice, payment), nil, scope: context.admin)
      assert judge(invoice, payment, context) == {:uncertain, :refused}
      link(context)
      assert linked(invoice, context) == []
    end
  end

  # Both pairs are certain, so the pass links neither.
  defp assert_rivals(pairs, context) do
    link(context)

    for {invoice, payment} <- pairs do
      assert linked(invoice, context) == []
      assert judge(invoice, payment, context) == {:uncertain, :rival}
    end
  end

  defp skipped(record, fun) do
    undone(fn ->
      Ash.Seed.update!(record, %{skip_invoicing: true})
      fun.()
    end)
  end

  defp judge(invoice, transaction, context),
    do: InvoiceMatching.judge_pair(CostInvoice, invoice.id, transaction.id, context.matcher)

  # The result of `fun`, without what it wrote.
  defp undone(fun) do
    {:error, result} = Repo.transaction(fn -> Repo.rollback(fun.()) end)
    result
  end

  defp link(context), do: assert(InvoiceMatching.match_cost_invoices(context.matcher) == :ok)

  defp linked(invoice, context),
    do: invoice |> Ash.load!(:transactions, scope: context.admin) |> Map.fetch!(:transactions) |> Enum.map(& &1.id)

  # A subscription in USD and its charge on a card of an account in PLN.
  defp cost!(context, attrs) do
    seed!(CostInvoice, context, attrs, %{
      seller: "Globex Cloud Inc.",
      seller_display_name: "Globex Cloud",
      invoice_identifier: "CI-#{System.unique_integer([:positive])}",
      sale_date: ~D[2027-01-10],
      issue_date: ~D[2027-01-10],
      due_date: ~D[2027-01-10],
      amount: Money.new!("USD", "-20.00"),
      inserted_at: hours_ago(24)
    })
  end

  defp charge!(context, attrs) do
    unique = System.unique_integer([:positive])

    seed!(Transaction, context, attrs, %{
      transaction_id: "TX-FIT-#{unique}",
      internal_transaction_id: "INT-TX-FIT-#{unique}",
      creditor_name: "GLOBEX CLOUD GLOBEX.COM",
      debtor_name: "Our Company",
      amount: Money.new!("PLN", "-75.00"),
      booking_date: ~D[2027-01-12],
      value_date: ~D[2027-01-12],
      remittance_information_unstructured: "Card 1234 20.00 USD 3.7500",
      bank_account_id: context.account_id,
      inserted_at: hours_ago(24)
    })
  end

  defp seed!(resource, context, attrs, defaults),
    do: Ash.Seed.seed!(resource, defaults |> Map.merge(attrs) |> Map.put(:organization_id, context.tenant))

  defp hours_ago(hours), do: DateTime.shift(DateTime.utc_now(), hour: -hours)
end
