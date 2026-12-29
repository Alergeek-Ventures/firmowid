defmodule Firmowid.Invoicing.Matching.OnlyOwedTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.ExpectedTransaction.Fulfilment
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.HistoryReconciliation
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.OnlyOwed
  alias Firmowid.Invoicing.Matching.RegressionPredictor
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceExpectedTransaction
  alias Firmowid.Scope

  # The rule's own start date.
  @starts ~D[2026-12-29]

  describe "fits?/3" do
    test "the whole amount from the buyer, or for the buyer or the invoice by its title" do
      assert fits?()
      assert fits?(%{debtor_name: "ACME STUDIO SPÓŁKA Z OGRANICZONĄ"})

      intermediary = %{debtor_name: "Payment Institution"}
      refute fits?(intermediary)

      assert fits?(
               Map.put(
                 intermediary,
                 :remittance_information_unstructured,
                 "From Acme Studio Sp. z o.o."
               )
             )

      assert fits?(Map.put(intermediary, :remittance_information_unstructured, "Faktura 7/03/2027"))

      refute fits?(%{amount: Money.new!("PLN", "1229.99")})
      refute fits?(%{amount: Money.new!("EUR", "1230.00")})
    end

    test "a transfer in a foreign currency may lack the banks' fee, and only that" do
      fits? = fn due, paid, attrs ->
        payment = Map.put(attrs, :amount, Money.new!("USD", paid))
        fits?(payment, [], [], %{effective_amount_due: Money.new!("USD", due)})
      end

      assert fits?.("4000.00", "3960.00", %{})
      # More than a fee, an overpayment, more than a small part of the amount, and somebody else's
      # transfer.
      refute fits?.("4000.00", "3940.00", %{})
      refute fits?.("4000.00", "4040.00", %{})
      refute fits?.("400.00", "360.00", %{})

      refute fits?.("4000.00", "3960.00", %{
               debtor_name: "Payment Institution",
               remittance_information_unstructured: "7/03/2027"
             })
    end

    test "only a transfer booked since the rule started" do
      invoice = %{issue_date: Date.add(@starts, -10)}
      assert fits?(%{booking_date: @starts}, [], [], invoice)
      refute fits?(%{booking_date: Date.add(@starts, -1)}, [], [], invoice)
    end

    test "not a partly paid invoice, nor a transfer that has paid a part of something" do
      # The transfer is the whole amount due, then exactly the rest.
      refute fits?(%{}, [], [], %{outstanding_amount: Money.new!("PLN", "1000.00")})

      refute fits?(%{}, [], [], %{
               effective_amount_due: Money.new!("PLN", "2230.00"),
               outstanding_amount: Money.new!("PLN", "1230.00")
             })

      refute fits?(%{unassigned_amount: Money.new!("PLN", "1000.00")})
    end

    test "not a payment that came before the invoice" do
      refute fits?(%{booking_date: ~D[2027-03-09]})
    end

    test "not a payment whose title says that it is for something else" do
      for title <- [
            "Pro forma 3",
            "PRO-FORMA",
            "proforma",
            "Zaliczka",
            "zaliczki",
            "Przedpłata",
            "PRZEDPLATA",
            "przedpłacone usługi",
            "wpłata na poczet usług",
            "Zadatek",
            "zadatku",
            "Kaucja",
            "kaucję",
            "Depozyt",
            "depozytu",
            "w depozycie",
            "Pożyczka",
            "POZYCZKI",
            "Nota obciążeniowa",
            "NOTA UZNANIOWA",
            "notę",
            "noty",
            "II rata",
            "ratę",
            "7/03/2027 część 1",
            "czesc",
            "Zamówienie",
            "Oferta",
            "Korekta",
            "KOR",
            "Zwrot",
            "Advance",
            "advance payment",
            "Prepayment",
            "pre-payment",
            "prepaid",
            "Down payment",
            "downpayment",
            "Deposit",
            "security deposits",
            "Loan",
            "Reimbursement",
            "Credit note",
            "debit notes",
            "Refund",
            "Instalment",
            "part 2",
            "partial payment",
            "Order 1234"
          ] do
        assert {title, fits?(%{remittance_information_unstructured: title})} == {title, false}
      end

      for title <- ["Usługi", "Partnerstwo", "Notariusz", "Advanced services", "Separate rooms"] do
        assert {title, fits?(%{remittance_information_unstructured: title})} == {title, true}
      end
    end

    test "not when the title has another number, also beside the invoice's own" do
      for title <- [
            "FV 7/03/2027, 8/03/2027",
            "FV 7/03/2027 i 8/2027",
            "Faktury 7/03/2027 oraz 8",
            "FV/KL/7/03/2027",
            "7/03/2027/A",
            "Faktura 03/2027",
            "FS/ABC/123",
            "7/03/2027 5260250274-20270310-0A7B3C9D1E2F-4A"
          ] do
        assert {title, fits?(%{remittance_information_unstructured: title})} == {title, false}
      end

      for title <- [
            "/VAT/230,00/IDC/1234567890/INV/FV 7/03/2027/TXT/usługi",
            "Faktura VAT nr 7/03/2027 z dnia 10.03.2027",
            "FV 7/03/2027, 1230,00 PLN",
            "FV 7/03/20 27",
            "Usługi 12.03.2027"
          ] do
        assert {title, fits?(%{remittance_information_unstructured: title})} == {title, true}
      end

      # A correction's, which is not in Firmowid yet.
      refute fits?(%{remittance_information_unstructured: "2/03/2027/FK Acme Studio"})
      refute fits?(%{remittance_information_unstructured: "/NIP/1234563218/6/03/2027"})
      assert fits?(%{remittance_information_unstructured: "/NIP/1234563218/7/03/2027"})
      assert fits?(%{remittance_information_unstructured: "Usługi 03/2027"})
    end

    test "not when another document of the buyer waits for the amount" do
      another = &invoice(Map.merge(%{id: "another", invoice_number: "8/03/2027"}, &1))

      refute fits?(%{}, [another.(%{})])
      # However old, in whatever state, and with its rest still due.
      refute fits?(%{}, [another.(%{issue_date: ~D[2026-01-10]})])
      refute fits?(%{}, [another.(%{issue_date: nil, invoice_number: nil})])
      refute fits?(%{}, [another.(%{reconciliation_status: :skipped})])

      refute fits?(%{}, [
               another.(%{
                 effective_amount_due: Money.new!("PLN", "2230.00"),
                 outstanding_amount: Money.new!("PLN", "1230.00")
               })
             ])

      # Under another name, but with the same tax ID.
      refute fits?(%{}, [
               another.(%{effective_buyer_display_name_label: "Budmax", buyer_id: "1234563218"})
             ])

      paid = %{reconciliation_status: :matched, outstanding_amount: Money.new!("PLN", "0")}
      assert fits?(%{}, [another.(paid)])
      assert fits?(%{}, [another.(%{effective_amount_due: Money.new!("PLN", "1000.00")})])

      assert fits?(%{}, [
               another.(%{effective_buyer_display_name_label: "Budmax", buyer_id: "5260250274"})
             ])
    end

    test "not when the invoice has a correction, which the payment may be for" do
      refute fits?(%{}, [], [], %{is_corrected: true})
    end

    test "after a month only when the buyer is not billed the same amount regularly" do
      late = %{booking_date: ~D[2027-04-20]}

      last_month =
        invoice(%{
          id: "last month",
          issue_date: ~D[2027-02-10],
          reconciliation_status: :matched,
          outstanding_amount: Money.new!("PLN", "0")
        })

      assert fits?(late)
      refute fits?(late, [last_month])
      assert fits?(%{}, [last_month])
    end

    test "not when another payment could be the invoice's" do
      twin = &payment(Map.merge(%{id: "twin", reconciliation_status: :matched}, &1))

      refute fits?(%{}, [], [twin.(%{booking_date: ~D[2027-03-26]})])
      assert fits?(%{}, [], [twin.(%{booking_date: ~D[2027-02-24]})])
      # Nobody linked last month's yet, so it may be this invoice's, paid early.
      refute fits?(%{}, [], [
               twin.(%{booking_date: ~D[2027-02-24], reconciliation_status: :pending})
             ])

      # Paid by somebody else for the buyer, and given twice under different titles.
      by_other = %{
        debtor_name: "Jan Kowalski",
        remittance_information_unstructured: "FV 7/03/2027"
      }

      assert fits?(by_other)
      refute fits?(by_other, [], [twin.(%{debtor_name: "Jan Kowalski"})])

      assert fits?(%{}, [], [twin.(%{debtor_name: "Budmax"})])
      assert fits?(%{}, [], [twin.(%{amount: Money.new!("PLN", "1000.00")})])
    end

    # A payer who is not recognized.
    test "not by a title whose number of the invoice reads as a period" do
      by_other = &%{debtor_name: "Budmax", remittance_information_unstructured: &1}
      period = %{invoice_number: "03/2027"}

      refute fits?(by_other.("Abonament 03/2027"), [], [], period)
      refute fits?(by_other.("Abonament 12/03"), [], [], %{invoice_number: "12/03"})
      assert fits?(by_other.("Faktura 03/2027"), [], [], period)

      assert fits?(%{remittance_information_unstructured: "Abonament 03/2027"}, [], [], period)
    end

    test "not by a bare number that reads as a date from a payer nobody recognizes" do
      for {number, title} <- [
            {"7/03/2027", "7/03/2027"},
            {"7/03/2027", "Abonament 07/03/2027"},
            {"07.03.2027", "Abonament 07.03.2027"},
            {"7-3-2027", "Abonament 7-3-2027"},
            {"2027/03/7", "Abonament 2027/03/7"},
            {"FV 7/03/27", "Abonament 7/03/27"},
            {"03/25/2027", "Abonament 03/25/2027"}
          ] do
        payment = %{debtor_name: "Budmax", remittance_information_unstructured: title}
        assert {title, fits?(payment, [], [], %{invoice_number: number})} == {title, false}
      end

      # It cannot be a day.
      payment = %{debtor_name: "Budmax", remittance_information_unstructured: "45/03/2027"}
      assert fits?(payment, [], [], %{invoice_number: "45/03/2027"})
    end

    test "by a number that reads as a date after a word for an invoice, or from the buyer" do
      assert fits?(%{
               debtor_name: "Budmax",
               remittance_information_unstructured: "FV 7/03/2027"
             })

      assert fits?(%{remittance_information_unstructured: "7/03/2027"})
    end

    test "not by an amount in the title that has the digits of the invoice's number" do
      for {number, amount, title, links?} <- [
            {"FV 1230", "1230.00", "Zaplata 1230,00 PLN", false},
            {"FV 12300", "12300.00", "Zaplata 12300,00 PLN", false},
            {"FV 1230", "1230.00", "Faktura 1230,00 PLN", false},
            {"FV 1230", "1230.00", "Faktura 1230,00", false},
            {"FV 12/03", "12.03", "Faktura 12,03 PLN", false},
            {"FV 1230", "1230.00", "FV 1230", true},
            {"FV 1230", "1230.00", "FV 1230, 1230,00 PLN", true}
          ] do
        amount = Money.new!("PLN", amount)

        payment = %{
          debtor_name: "Budmax",
          amount: amount,
          remittance_information_unstructured: title
        }

        invoice = %{invoice_number: number, effective_amount_due: amount}
        assert {title, fits?(payment, [], [], invoice)} == {title, links?}
      end

      # Its number tells nothing then, but the buyer does.
      title = %{remittance_information_unstructured: "Faktura 1230,00 PLN"}
      assert fits?(title, [], [], %{invoice_number: "FV 1230"})
    end

    test "not when a short series after a space makes the number another one" do
      for title <- [
            "7/03/2027 B",
            "FV 7/03/2027 KOR",
            "FV 7/03/2027 WDT usługi",
            "FV 7/03/2027 B2",
            "FV 7/03/2027 - B",
            # Nothing follows, so it is no preposition.
            "FV 7/03/2027 Z"
          ] do
        assert {title, fits?(%{remittance_information_unstructured: title})} == {title, false}
      end

      for title <- [
            "7/03/2027 za marzec",
            "FV 7/03/2027 ZA MARZEC",
            "FV 7/03/2027 z dnia 10.03.2027",
            "FV 7/03/2027 usługi",
            "FV 7/03/2027 PLN 1230,00"
          ] do
        assert {title, fits?(%{remittance_information_unstructured: title})} == {title, true}
      end
    end

    test "not when another series stands before the same digits" do
      own = %{invoice_number: "FV ABC 7/03/2027"}

      for {title, links?} <- [
            {"FV XYZ 7/03/2027", false},
            {"XYZ 7/03/2027", false},
            {"FV XYZ nr 7/03/2027", false},
            {"Faktura XYZ nr 7/03/2027", false},
            {"FV ABC nr 7/03/2027", true},
            {"FV ABC 7/03/2027", true},
            {"ABC 7/03/2027", true},
            {"FV 7/03/2027", true},
            {"za 7/03/2027", true}
          ] do
        assert {title, fits?(%{remittance_information_unstructured: title}, [], [], own)} ==
                 {title, links?}
      end
    end

    test "not when a suffix makes the number another one" do
      for title <- [
            "FV 7/03/2027_B",
            "FV 7/03/2027.B",
            "FV 7/03/2027-B",
            "FV 7/03/2027/KOREKTY",
            "Usługi 7/03/2027-2"
          ] do
        assert {title, fits?(%{remittance_information_unstructured: title})} == {title, false}
      end
    end

    test "not when a series stands between the word for an invoice and another number" do
      for title <- ["FV ABC 99/2027", "Faktura nr ABC XY 99"] do
        assert {title, fits?(%{remittance_information_unstructured: title})} == {title, false}
      end

      # A year alone is no number.
      assert fits?(%{remittance_information_unstructured: "Faktura za marzec 2027"})
    end

    test "not when the bank broke another KSeF number between the fields of the title" do
      # Without an "F", which reads as a word for an invoice.
      number = "5260250274-20270311-0A7B3C9D1E24-5B"

      broken =
        for at <- 1..(String.length(number) - 1) do
          {before, rest} = String.split_at(number, at)
          before <> " | " <> rest
        end

      linked = Enum.filter(broken, &fits?(%{remittance_information_unstructured: &1}))
      assert linked == []

      # This invoice's own.
      own = %{ksef_number: number}

      left =
        Enum.reject(broken, &fits?(%{remittance_information_unstructured: &1}, [], [], own))

      assert left == []
    end

    test "not a payment that was taken back" do
      for title <- [
            "Storno",
            "stornowanie przelewu",
            "Reversal",
            "payment reversed",
            "Chargeback",
            "charge-back",
            "zwrot środków",
            "Cofnięcie płatności"
          ] do
        assert {title, fits?(%{remittance_information_unstructured: title})} == {title, false}
      end
    end
  end

  test "automatic matching links the pair the score leaves and tells that the model did not" do
    admin = admin_fixture()
    tenant = admin.member.organization_id
    scope = Scope.new!(admin, tenant)
    account_id = bank_account_fixture!(admin).id

    # The buyers and the amounts differ, so the cases do not meet.
    [alone, pro_forma, twin, refused_number] =
      for {buyer, net} <- [
            {"Acme", 1000},
            {"Budmax", 2000},
            {"Cegielnia", 3000},
            {"Drukarnia", 4000}
          ] do
        invoice = sale!(tenant, buyer, net)
        payment = transfer!(tenant, account_id, buyer, net)
        {invoice, payment}
      end

    pro_forma!(tenant, "Budmax", 2000)
    transfer!(tenant, account_id, "Cegielnia", 3000)

    refused_number
    |> elem(1)
    |> Ash.Seed.update!(%{remittance_information_unstructured: "Faktura 99/02/2027"})

    assert InvoiceMatching.match_sales_invoices(InvoiceMatching.matcher_scope(tenant)) == :ok

    {invoice, payment} = alone
    invoice = Invoicing.get_sales_invoice!(invoice.id, load: [:transactions], scope: scope)
    assert [%{id: linked_id}] = invoice.transactions
    assert linked_id == payment.id

    assert %{transaction_match: %{source: :only_owed}} =
             Ash.load!(invoice, [transaction_match: %{transaction_id: payment.id}], scope: scope)

    # Each of the others stays a proposal.
    pending = InvoiceMatching.list_pending_transactions(scope)

    proposed =
      for {invoice, _, _} <- InvoiceMatching.recommendations(pending, scope, 0.5), do: invoice.id

    for {invoice, _payment} <- [pro_forma, twin, refused_number] do
      assert %{transactions: []} =
               Invoicing.get_sales_invoice!(invoice.id, load: [:transactions], scope: scope)

      assert invoice.id in proposed
    end
  end

  describe "automatic matching, with real records," do
    setup do: company()

    test "leaves a payment that the same buyer's document under another name may be for",
         context do
      # The bank's name is like the first one's. The second has only a word of it, or a tax ID of the
      # first one's.
      for {named, other, net, attrs} <- [
            {"Budmax", "Jan Kowalski Usługi Remontowe Budmax", 1000, %{}},
            {"Nowakowski Marek", "Studio Reklamy Nowakowska", 2000, %{}},
            {"Cegielnia", "Zakład Ceramiki", 3000, %{buyer_id: "PL 123-456-32-18"}}
          ] do
        invoice = sale!(context.tenant, named, net, %{buyer_id: "1234563218"})
        sale!(context.tenant, other, net, attrs)
        transfer!(context.tenant, context.account.id, named, net)

        assert {named, paid?(invoice, context)} == {named, false}
      end
    end

    test "leaves a payment from an account that paid another open buyer before", context do
      account = %{debtor_account: "PL61109010140000071219812874"}
      earlier = sale!(context.tenant, "Nowak i Wspólnicy", 700, %{issue_date: ~D[2026-02-10]})

      paid = transfer!(context.tenant, context.account.id, "Nowak", 700, ~D[2026-02-20], account)
      Invoicing.connect_sales_invoice_transactions!(earlier, [paid.id], scope: context.scope)

      invoice = sale!(context.tenant, "Acme", 1000)
      sale!(context.tenant, "Nowak i Wspólnicy", 1000)
      transfer!(context.tenant, context.account.id, "Acme", 1000, ~D[2027-03-25], account)

      refute paid?(invoice, context)
    end

    test "leaves a payment of what another document asked for before its correction", context do
      invoice = sale!(context.tenant, "Acme", 1000)
      corrected = sale!(context.tenant, "Acme", 1000)

      correction =
        sale!(context.tenant, "Acme", 650, %{
          ksef_invoice_kind: :kor,
          corrected_invoice_id: corrected.id
        })

      transfer!(context.tenant, context.account.id, "Acme", 1000)
      refute paid?(invoice, context)

      # Cancelled, it asks for nothing: the money is for the invoice issued instead.
      [item] =
        Ash.load!(correction, :sales_invoice_items, scope: context.scope).sales_invoice_items

      Ash.Seed.update!(item, %{unit_price: Decimal.new(0)})
      assert paid?(invoice, context)
    end

    test "leaves a payment whose title names another document, however it is numbered", context do
      sale!(context.tenant, "Drukarnia", 5000, %{invoice_number: "KL-77-B"})
      ksef = &"5260250274-20270310-0A7B3C9D1E2F-#{&1}"

      for {buyer, own, title, links?} <- [
            {"Acme", %{invoice_number: "7/03/2027"}, "FV/2027/08", false},
            {"Cegielnia", %{}, "usługi KL-77-B", false},
            {"Fotograf", %{ksef_number: ksef.("4A")}, ksef.("5B"), false},
            {"Introligator", %{ksef_number: ksef.("8E")}, ksef.("8E"), true}
          ] do
        invoice = sale!(context.tenant, buyer, 1000 + byte_size(buyer), own)

        transfer!(
          context.tenant,
          context.account.id,
          buyer,
          1000 + byte_size(buyer),
          ~D[2027-04-05],
          %{
            remittance_information_unstructured: title
          }
        )

        assert {title, paid?(invoice, context)} == {title, links?}
      end
    end

    test "leaves the organization's own money", context do
      invoice = sale!(context.tenant, "Acme", 1000)
      own = %{debtor_account: context.account.iban}
      own = transfer!(context.tenant, context.account.id, "Acme", 1000, ~D[2027-03-25], own)
      refute paid?(invoice, context)

      Ash.Seed.update!(own, %{debtor_account: "PL61109010140000071219812874"})
      assert paid?(invoice, context)
    end

    test "links nothing by this rule while the KSeF history is being settled", context do
      invoice = sale!(context.tenant, "Acme", 1000, %{awaiting_history_reconciliation: true})
      transfer!(context.tenant, context.account.id, "Acme", 1000)

      refute paid?(invoice, context)
      assert HistoryReconciliation.reconcile(context.tenant, 20) == :done

      assert %{skip_invoicing: true, transactions: []} =
               Invoicing.get_sales_invoice!(invoice.id,
                 load: [:transactions],
                 scope: context.scope
               )
    end

    test "closes the invoice, also when the banks took a fee larger than a small rest", context do
      euro = %{currency: "EUR", currency_rate_source: :document}

      for {buyer, attrs, paid, part} <- [
            {"Acme", %{}, gross(1000), gross(1000)},
            {"Budmax", euro, Money.new!("EUR", "1205.00"), nil}
          ] do
        invoice = sale!(context.tenant, buyer, 1000, attrs)
        date = ~D[2027-03-25]
        transfer!(context.tenant, context.account.id, buyer, 1000, date, %{amount: paid})
        assert paid?(invoice, context)

        load = [:reconciliation_status, :transactions_join_assoc]
        invoice = Invoicing.get_sales_invoice!(invoice.id, load: load, scope: context.scope)
        assert [%{amount: ^part}] = invoice.transactions_join_assoc
        assert {buyer, invoice.reconciliation_status} == {buyer, :matched}
      end
    end

    test "leaves every payment that an invoice which cannot be judged might have fitted",
         context do
      invoice = sale!(context.tenant, "Acme", 1000)
      payment = transfer!(context.tenant, context.account.id, "Acme", 1000)

      # Another buyer's, which the rule does not take for a rival. Its currency has no exchange rate.
      failing =
        sale!(context.tenant, "Drukarnia", 500, %{
          currency: "KZT",
          currency_rate_source: :document
        })

      matcher = InvoiceMatching.matcher_scope(context.tenant)
      judge = fn -> InvoiceMatching.judge_pair(SalesInvoice, invoice.id, payment.id, matcher) end

      assert {:error, %InvoiceMatching.PassError{count: 1}} =
               InvoiceMatching.match_sales_invoices(matcher)

      assert transfer_ids(invoice, context) == []
      assert judge.() == {:uncertain, :rival}

      # The payment is no longer within its dates.
      Ash.Seed.update!(failing, %{issue_date: ~D[2027-09-10], due_date: ~D[2027-09-24]})
      assert judge.() == :certain
      assert paid?(invoice, context)
    end

    test "leaves a payment that the model is as sure is for another invoice", context do
      by_rule = sale!(context.tenant, "Acme", 1000)
      # For 1229.00, which the title tells, and issued the day before the payment.
      by_model = sale!(context.tenant, "Acme", "999.19", %{issue_date: ~D[2027-03-24]})

      payment =
        transfer!(context.tenant, context.account.id, "Acme", 1000, ~D[2027-03-25], %{
          remittance_information_unstructured: "Usługi 1229 PLN"
        })

      assert_rivals([{by_rule, payment}, {by_model, payment}], context)

      # Each is certain without the other.
      skipped = Ash.Seed.update!(by_model, %{skip_invoicing: true})
      assert judgement(by_rule, payment, context) == :certain
      Ash.Seed.update!(skipped, %{skip_invoicing: false})
      Ash.Seed.update!(by_rule, %{skip_invoicing: true})
      assert judgement(by_model, payment, context) == :certain
    end

    test "leaves an invoice that the model is as sure another payment is for", context do
      invoice = sale!(context.tenant, "Acme", 1000)
      by_rule = transfer!(context.tenant, context.account.id, "Acme", 1000)

      by_model =
        transfer!(context.tenant, context.account.id, "Acme", 1000, ~D[2027-03-11], %{
          amount: Money.new!("PLN", "1231.00"),
          remittance_information_unstructured: "Usługi 1230 PLN"
        })

      assert_rivals([{invoice, by_rule}, {invoice, by_model}], context)

      skipped = Ash.Seed.update!(by_model, %{skip_invoicing: true})
      assert judgement(invoice, by_rule, context) == :certain
      Ash.Seed.update!(skipped, %{skip_invoicing: false})
      Ash.Seed.update!(by_rule, %{skip_invoicing: true})
      assert judgement(invoice, by_model, context) == :certain
    end

    test "leaves a payment while any import of the KSeF history is unsettled", context do
      # Long before the invoices the rule compares.
      old =
        sale!(context.tenant, "Drukarnia", 500, %{
          issue_date: ~D[2026-01-10],
          due_date: ~D[2026-01-24],
          skip_invoicing: true,
          awaiting_history_reconciliation: true
        })

      invoice = sale!(context.tenant, "Acme", 1000)
      transfer!(context.tenant, context.account.id, "Acme", 1000)
      refute paid?(invoice, context)

      Ash.Seed.update!(old, %{awaiting_history_reconciliation: false})
      assert paid?(invoice, context)
    end

    test "leaves a payment from whom another invoice names as its payer", context do
      for {role, net} <- [payer: 1000, co_buyer: 2000] do
        own = sale!(context.tenant, "Acme", net)

        another =
          sale!(context.tenant, "Budmax", net, %{
            third_parties: [
              %{index: 0, role: role, full_name: "Acme", organization_id: context.tenant}
            ]
          })

        transfer!(context.tenant, context.account.id, "Acme", net)
        assert {role, paid?(own, context)} == {role, false}
        assert {role, paid?(another, context)} == {role, false}
      end
    end

    test "leaves a payment expected for an invoice paid on issue", context do
      invoice = sale!(context.tenant, "Acme", 1000)
      paid_on_issue = sale!(context.tenant, "Acme", 1000)
      expected = expected!(context.tenant, "Acme", 1000)

      Ash.Seed.seed!(SalesInvoiceExpectedTransaction, %{
        sales_invoice_id: paid_on_issue.id,
        expected_transaction_id: expected.id,
        organization_id: context.tenant
      })

      transfer!(context.tenant, context.account.id, "Acme", 1000)
      refute paid?(invoice, context)
      assert transfer_ids(paid_on_issue, context) == []

      # It came.
      payout = transfer!(context.tenant, context.account.id, "Payment Institution", 1000)

      Ash.Seed.seed!(Fulfilment, %{
        expected_transaction_id: expected.id,
        transaction_id: payout.id,
        organization_id: context.tenant
      })

      Ash.Seed.update!(payout, %{booking_date: ~D[2027-02-10]})
      assert paid?(invoice, context)
    end

    test "leaves a payment that a person expects for something else", context do
      invoice = sale!(context.tenant, "Acme", 1000)
      expected!(context.tenant, "Acme", 1000, ~D[2026-01-10])
      transfer!(context.tenant, context.account.id, "Acme", 1000)
      refute paid?(invoice, context)
    end

    test "leaves a payment from a payer that a correction of another invoice added", context do
      invoice = sale!(context.tenant, "Acme", 1000)
      another = sale!(context.tenant, "Budmax", 1000)

      sale!(context.tenant, "Budmax", 1000, %{
        ksef_invoice_kind: :kor,
        corrected_invoice_id: another.id,
        third_parties: [
          %{index: 0, role: :payer, full_name: "Acme", organization_id: context.tenant}
        ]
      })

      transfer!(context.tenant, context.account.id, "Acme", 1000)
      refute paid?(invoice, context)
    end

    test "leaves a payment of the rest of an expected one", context do
      for {buyer, parts, links?} <- [
            {"Acme", [500], false},
            {"Budmax", [700, 800], true},
            {"Cegielnia", [600], true}
          ] do
        invoice = sale!(context.tenant, buyer, 1000)
        expected = expected!(context.tenant, buyer, 1500)

        for net <- parts do
          part = transfer!(context.tenant, context.account.id, buyer, net, ~D[2027-03-12])
          fulfil!(context.tenant, expected, part)
        end

        transfer!(context.tenant, context.account.id, buyer, 1000)
        assert {buyer, paid?(invoice, context)} == {buyer, links?}
      end
    end

    test "leaves a payment while nobody can tell the rest of the buyer's expected one", context do
      invoice = sale!(context.tenant, "Acme", 1000)
      # A payout for two.
      payout = transfer!(context.tenant, context.account.id, "Payment Institution", 600)

      for buyer <- ["Acme", "Budmax"],
          do: fulfil!(context.tenant, expected!(context.tenant, buyer, 1500), payout)

      transfer!(context.tenant, context.account.id, "Acme", 1000)
      refute paid?(invoice, context)
    end

    test "leaves a payment while one payment for two expected ones hides their rest", context do
      for {buyer, parts} <- [{"Acme", [1000]}, {"Budmax", [600, 600]}] do
        invoice = sale!(context.tenant, buyer, 1000)
        expected = for _ <- 1..2, do: expected!(context.tenant, buyer, 1000)

        for net <- parts do
          part = transfer!(context.tenant, context.account.id, buyer, net, ~D[2027-03-01])
          for one <- expected, do: fulfil!(context.tenant, one, part)
        end

        transfer!(context.tenant, context.account.id, buyer, 1000)
        assert {buyer, paid?(invoice, context)} == {buyer, false}
      end
    end

    test "leaves a payment that a pro forma of the buyer under a display name may be for",
         context do
      invoice = sale!(context.tenant, "Acme", 1000)

      context.tenant
      |> pro_forma!("Acme", 1000)
      |> Ash.Seed.update!(%{buyer_display_name: "Stały klient"})

      transfer!(context.tenant, context.account.id, "Acme", 1000)
      refute paid?(invoice, context)
    end

    test "leaves a payment that an invoice corrected to the buyer's tax ID may be for", context do
      invoice = sale!(context.tenant, "Acme", 1000, %{buyer_id: "1234563218"})
      another = sale!(context.tenant, "Budmax", 1000, %{buyer_id: "5260250274"})

      sale!(context.tenant, "Budmax", 1000, %{
        buyer_id: "PL1234563218",
        ksef_invoice_kind: :kor,
        corrected_invoice_id: another.id
      })

      transfer!(context.tenant, context.account.id, "Acme", 1000)
      refute paid?(invoice, context)
    end

    test "recognizes the account that paid another buyer however it is written", context do
      earlier = sale!(context.tenant, "Nowak i Wspólnicy", 700, %{issue_date: ~D[2026-02-10]})

      paid =
        transfer!(context.tenant, context.account.id, "Nowak", 700, ~D[2026-02-20], %{
          debtor_account: "61 1090 1014 0000 0712 1981 2874"
        })

      Invoicing.connect_sales_invoice_transactions!(earlier, [paid.id], scope: context.scope)

      invoice = sale!(context.tenant, "Acme", 1000)
      sale!(context.tenant, "Nowak i Wspólnicy", 1000)

      transfer!(context.tenant, context.account.id, "Acme", 1000, ~D[2027-03-25], %{
        debtor_account: "PL61109010140000071219812874"
      })

      refute paid?(invoice, context)
    end

    # A possible refund is a second certain claim to the payment, so neither is linked.
    test "leaves a payment that may be what the buyer gives back as a seller", context do
      # Unless the correction is of another seller, or for another amount.
      for {buyer, seller, net, links?} <- [
            {"Acme", "Acme", 1000, false},
            {"Budmax", "Cegielnia", 1000, true},
            {"Drukarnia", "Drukarnia", 990, true}
          ] do
        invoice = sale!(context.tenant, buyer, 1000)
        correction!(context.tenant, seller, net)
        payment = transfer!(context.tenant, context.account.id, buyer, 1000)

        judged = if links?, do: :certain, else: {:uncertain, :possible_refund}
        assert {buyer, judgement(invoice, payment, context)} == {buyer, judged}
        assert {buyer, paid?(invoice, context)} == {buyer, links?}
      end
    end

    test "leaves a payment that may be a refund also when the model is sure of the sale",
         context do
      invoice = sale!(context.tenant, "Acme", 1000)
      title = %{remittance_information_unstructured: invoice.invoice_number}
      payment = transfer!(context.tenant, context.account.id, "Acme", 1000, ~D[2027-03-12], title)

      assert RegressionPredictor.confident_match?(score(invoice, payment, context))
      assert judgement(invoice, payment, context) == :certain

      correction!(context.tenant, "Acme", 1000)
      assert judgement(invoice, payment, context) == {:uncertain, :possible_refund}
      refute paid?(invoice, context)
    end

    test "a payment that may be a refund still rivals another one of the invoice", context do
      invoice = sale!(context.tenant, "Acme", 1000)
      correction!(context.tenant, "Acme", 1000)
      by_rule = transfer!(context.tenant, context.account.id, "Acme", 1000)

      by_model =
        transfer!(context.tenant, context.account.id, "Acme", 1000, ~D[2027-03-22], %{
          amount: Money.new!("PLN", "1220.00"),
          remittance_information_unstructured: invoice.invoice_number
        })

      assert_rivals([{invoice, by_rule}, {invoice, by_model}], context)

      Ash.Seed.update!(by_rule, %{skip_invoicing: true})
      assert paid?(invoice, context)
    end

    test "a possible refund holds back what another sale just as certain would", _context do
      for rival <- [:refund, :sale] do
        context = %{tenant: tenant, account: %{id: account_id}} = company()
        account = %{debtor_account: "PL27114020040000300201355387"}
        title = %{remittance_information_unstructured: "Usługi 1229 PLN"}

        # The payment fits this sale by the rule, and by the model the other one for 1229.00.
        claimed = sale!(tenant, "Acme", 1000)
        transfer!(tenant, account_id, "Acme", 1000, ~D[2027-03-25], Map.merge(title, account))

        case rival do
          :refund -> correction!(tenant, "Acme", 1000)
          :sale -> sale!(tenant, "Acme", "999.19", %{issue_date: ~D[2027-03-24]})
        end

        # Another payment of the same sale waits too.
        transfer!(tenant, account_id, "Acme", 1000, ~D[2027-03-22], %{
          amount: Money.new!("PLN", "1220.00"),
          remittance_information_unstructured: claimed.invoice_number
        })

        # Pairs that share neither side are linked, also when it is from the same account.
        same_account = sale!(tenant, "Budmax", 500)
        expected!(tenant, "Acme", 500)
        transfer!(tenant, account_id, "Budmax", 500, ~D[2027-03-25], account)

        unrelated = sale!(tenant, "Cegielnia", 700)
        transfer!(tenant, account_id, "Cegielnia", 700)

        paid = Enum.map([claimed, same_account, unrelated], &paid?(&1, context))
        assert {rival, paid} == {rival, [false, true, true]}
      end
    end

    test "links a payment once a person settled the refund or refused it", context do
      invoice = sale!(context.tenant, "Acme", 1000)
      correction = correction!(context.tenant, "Acme", 1000)
      refund = transfer!(context.tenant, context.account.id, "Acme", 1000, ~D[2027-03-12])
      refute paid?(invoice, context)

      Invoicing.connect_cost_invoice_transactions!(correction, [refund.id], scope: context.scope)
      payment = transfer!(context.tenant, context.account.id, "Acme", 1000, ~D[2027-04-05])
      assert paid?(invoice, context)
      assert transfer_ids(invoice, context) == [payment.id]

      invoice = sale!(context.tenant, "Budmax", 1000)
      correction = correction!(context.tenant, "Budmax", 1000)
      payment = transfer!(context.tenant, context.account.id, "Budmax", 1000)
      refute paid?(invoice, context)

      Invoicing.connect_cost_invoice_transactions!(correction, [payment.id], scope: context.scope)

      Invoicing.disconnect_cost_invoice_transactions!(correction, [payment.id], scope: context.scope)

      assert paid?(invoice, context)
    end

    test "leaves a payment that other invoices of the buyer add up to", context do
      title = %{remittance_information_unstructured: "Zapłata za dwie faktury"}

      for {buyer, parts, links?} <- [
            {"Acme", [500, 500], false},
            {"Budmax", [200, 300, 500], false},
            {"Cegielnia", [500, 400], true},
            {"Drukarnia", [], true}
          ] do
        invoice = sale!(context.tenant, buyer, 1000)
        for net <- parts, do: sale!(context.tenant, buyer, net)
        transfer!(context.tenant, context.account.id, buyer, 1000, ~D[2027-03-25], title)

        assert {buyer, paid?(invoice, context)} == {buyer, links?}
      end
    end
  end

  defp company do
    admin = admin_fixture()
    tenant = admin.member.organization_id

    %{
      tenant: tenant,
      account: bank_account_fixture!(admin),
      scope: Scope.new!(admin, tenant)
    }
  end

  # Both pairs are certain, so the pass links neither.
  defp assert_rivals(pairs, context) do
    for {invoice, payment} <- pairs do
      refute paid?(invoice, context)
      assert judgement(invoice, payment, context) == {:uncertain, :rival}
    end
  end

  defp judgement(invoice, payment, %{tenant: tenant}) do
    matcher = InvoiceMatching.matcher_scope(tenant)
    InvoiceMatching.judge_pair(SalesInvoice, invoice.id, payment.id, matcher)
  end

  defp score(invoice, payment, %{tenant: tenant}) do
    invoice =
      Invoicing.get_sales_invoice!(invoice.id,
        load: [:effective_buyer_display_name_label, :effective_amount_due, :outstanding_amount],
        scope: InvoiceMatching.matcher_scope(tenant)
      )

    [{_payment, score}] = InvoiceMatching.score_and_sort_transactions(invoice, [payment])
    score
  end

  # Runs the pass and tells whether the invoice has a transfer.
  defp paid?(invoice, %{tenant: tenant} = context) do
    assert InvoiceMatching.match_sales_invoices(InvoiceMatching.matcher_scope(tenant)) == :ok
    transfer_ids(invoice, context) != []
  end

  defp transfer_ids(invoice, %{scope: scope}) do
    invoice = Invoicing.get_sales_invoice!(invoice.id, load: [:transactions], scope: scope)
    Enum.map(invoice.transactions, & &1.id)
  end

  defp fits?(payment \\ %{}, documents \\ [], payments \\ [], invoice \\ %{}) do
    invoice = invoice(invoice)
    payment = payment(payment)

    owed = %OnlyOwed{
      documents: [invoice | documents],
      payments: [payment | payments],
      own_accounts: %{ibans: MapSet.new(), name: nil}
    }

    OnlyOwed.fits?(owed, invoice, payment)
  end

  defp invoice(attrs) do
    invoice =
      Map.merge(
        %{
          id: "invoice",
          invoice_number: "7/03/2027",
          buyer_id: "1234563218",
          effective_buyer_display_name_label: "Acme Studio Sp. z o.o.",
          issue_date: ~D[2027-03-10],
          due_date: ~D[2027-03-24],
          effective_amount_due: Money.new!("PLN", "1230.00"),
          effective_buyer_id: nil,
          effective_buyer_pesel: nil,
          effective_counterparty_id: nil,
          third_parties: [],
          latest_correction: nil,
          is_corrected: false,
          reconciliation_status: :pending
        },
        attrs
      )

    struct!(SalesInvoice, Map.put_new(invoice, :outstanding_amount, invoice.effective_amount_due))
  end

  defp payment(attrs) do
    payment =
      Map.merge(
        %{
          id: "payment",
          debtor_name: "ACME STUDIO SP. Z O.O.",
          booking_date: ~D[2027-03-25],
          amount: Money.new!("PLN", "1230.00"),
          remittance_information_unstructured: "Usługi",
          sales_invoices: []
        },
        attrs
      )

    struct!(Transaction, Map.put_new(payment, :unassigned_amount, payment.amount))
  end

  defp sale!(tenant, buyer, net, attrs \\ %{}) do
    sale = %{
      invoice_number: "#{System.unique_integer([:positive])}/03/2027",
      buyer_type: :company,
      buyer_full_name: buyer,
      seller_display_name: "Our Company",
      issue_date: ~D[2027-03-10],
      sale_date: ~D[2027-03-10],
      due_date: ~D[2027-03-24],
      payment_method: :transfer,
      currency: "PLN",
      organization_id: tenant,
      sales_invoice_items: [
        %{
          index: 0,
          name: "Usługa",
          quantity: Decimal.new(1),
          unit: "szt.",
          unit_price: Decimal.new(net),
          vat_rate: "23",
          organization_id: tenant
        }
      ]
    }

    Ash.Seed.seed!(SalesInvoice, Map.merge(sale, attrs))
  end

  defp correction!(tenant, seller, net) do
    Ash.Seed.seed!(CostInvoice, %{
      invoice_identifier: "KOR/#{seller}",
      invoice_type: :kor,
      seller: seller,
      seller_display_name: seller,
      amount: gross(net),
      issue_date: ~D[2027-03-10],
      sale_date: ~D[2027-03-10],
      organization_id: tenant
    })
  end

  defp pro_forma!(tenant, buyer, net) do
    Ash.Seed.seed!(ProFormaInvoice, %{
      number: "PRO/#{net}",
      invoice_type: :poland,
      issue_date: ~D[2027-03-01],
      due_date: ~D[2027-03-15],
      currency: "PLN",
      amount: gross(net),
      buyer_type: :company,
      buyer_full_name: buyer,
      items: [],
      organization_id: tenant
    })
  end

  defp expected!(tenant, buyer, net, date \\ ~D[2027-03-10]) do
    Ash.Seed.seed!(ExpectedTransaction, %{
      date: date,
      amount: gross(net),
      description: "Payment",
      counterparty_name: buyer,
      organization_id: tenant
    })
  end

  defp fulfil!(tenant, expected, transfer) do
    Ash.Seed.seed!(Fulfilment, %{
      expected_transaction_id: expected.id,
      transaction_id: transfer.id,
      organization_id: tenant
    })
  end

  defp transfer!(tenant, account_id, buyer, net, day \\ ~D[2027-03-25], attrs \\ %{}) do
    unique = System.unique_integer([:positive])

    transfer = %{
      transaction_id: "TX-OWED-#{unique}",
      internal_transaction_id: "INT-TX-OWED-#{unique}",
      debtor_name: buyer,
      creditor_name: "Our Company",
      amount: gross(net),
      booking_date: day,
      value_date: day,
      remittance_information_unstructured: "Usługi",
      bank_account_id: account_id,
      organization_id: tenant
    }

    Ash.Seed.seed!(Transaction, Map.merge(transfer, attrs))
  end

  defp gross(net), do: Money.new!("PLN", Decimal.mult(net, Decimal.new("1.23")))
end
