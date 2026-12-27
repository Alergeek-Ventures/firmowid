defmodule Firmowid.Invoicing.Matching.OnlyFittingTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Core
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CostInvoiceTransaction
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.CounterpartyIdentity
  alias Firmowid.Invoicing.Matching.OnlyFitting
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceExpectedTransaction
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.Workers.MatchingWorker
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

  test "chooses a likely pair only when nothing else fits its invoice or its payment" do
    invoice = subscription("first")
    payment = subscription_payment("first", ~D[2026-12-03])
    pair = {invoice, payment, 0.97}
    second = subscription("second")

    assert choose([pair]) == [pair]

    assert [pair, {second, subscription_payment("second", ~D[2026-12-04]), 0.97}]
           |> choose()
           |> length() == 2

    assert choose([pair, {invoice, subscription_payment("second", ~D[2026-12-04]), 0.85}]) == []
    assert choose([pair, {second, payment, 0.85}]) == []
    assert choose([{invoice, payment, 0.94}]) == []

    # A refund, last month's payment, an invoice whose twin may still be on its way, and a title
    # that names another invoice.
    assert choose([{%{invoice | effective_amount: Money.new!("PLN", "49.00")}, payment, 0.97}]) ==
             []

    assert choose([{invoice, %{payment | booking_date: ~D[2026-11-22]}, 0.97}]) == []
    assert choose([{%{invoice | inserted_at: DateTime.utc_now()}, payment, 0.97}]) == []

    named = %{payment | remittance_information_unstructured: "FV 11/12/2026"}
    assert choose([{%{invoice | invoice_identifier: "FV 12/12/2026"}, named, 0.97}]) == []
    assert [_pair] = choose([{%{invoice | invoice_identifier: "FV 11/12/2026"}, named, 0.97}])

    for title <- ["proforma 3/2027", "Pro-forma nr 3", "Zamówienie 1234", "II rata"] do
      assert choose([{invoice, %{payment | remittance_information_unstructured: title}, 0.97}]) ==
               []
    end
  end

  test "chooses only a pair booked and added since the start day" do
    # Already the 2nd in Poland.
    invoice = %{subscription("first") | inserted_at: ~U[2026-12-01 23:30:00Z]}
    payment = subscription_payment("first", ~D[2026-12-02])
    pair = {invoice, payment, 0.97}

    assert choose([pair], ~D[2026-12-02]) == [pair]
    assert choose([pair], ~D[2026-12-03]) == []

    assert choose([{invoice, %{payment | booking_date: ~D[2026-12-01]}, 0.97}], ~D[2026-12-02]) ==
             []

    old = %{invoice | id: "old", inserted_at: ~U[2026-12-01 12:00:00Z]}
    assert choose([{old, payment, 0.97}], ~D[2026-12-02]) == []
    # It still competes.
    assert choose([pair, {old, payment, 0.85}], ~D[2026-12-02]) == []
  end

  test "a likely cost is linked unless another invoice of the seller for the amount is there",
       context do
    cases = [
      alone: [],
      another_amount: [%{amount: "-1.01"}],
      later: [%{issue_date: ~D[2026-01-14]}],
      earlier: [%{issue_date: ~D[2025-12-10]}],
      another_tax_id: [%{seller_nip: "9999999999"}],
      foreign_prefix: [
        %{seller: "Other name", seller_display_name: "Other name", seller_nip: "IE1234565X"}
      ],
      corrected: [
        %{issue_date: ~D[2025-12-10], ksef_number: "KSEF-CORRECTED"},
        %{amount: "0.20", invoice_type: :kor, original_invoice_ksef_number: "KSEF-CORRECTED"}
      ],
      corrected_to_it: [
        %{issue_date: ~D[2025-12-10], amount: "-1.20", ksef_number: "KSEF-LOWERED"},
        %{amount: "0.20", invoice_type: :kor, original_invoice_ksef_number: "KSEF-LOWERED"}
      ],
      # Prepaid by a half of the amount of its case, the last one.
      rest_of_prepaid: [%{amount: "-1.50", paid_before_issue: Decimal.new(2 ** 8 * 50)}]
    ]

    # Every case has a seller and an amount of its own, so they do not meet.
    pairs =
      for {{name, others}, index} <- Enum.with_index(cases) do
        amount = &Decimal.mult(Decimal.new(&1), 2 ** index * 100)

        seller = %{
          seller: "Seller #{name}",
          seller_display_name: "Seller #{name}",
          seller_nip: "123456#{index}X"
        }

        cost =
          &cost!(context, seller |> Map.merge(&1) |> Map.update(:amount, amount.("-1"), amount))

        invoice = cost.(%{})
        # Settled outside the bank, so none of them waits.
        for other <- others, do: other |> Map.put(:skip_invoicing, true) |> cost.()

        payment = transfer!(context, amount.("-1"), %{creditor_name: "Seller #{name}"})
        {name, invoice, payment}
      end

    link(context)

    assert linked_cases(pairs, context) == [:alone, :another_amount]
  end

  test "another document of the seller that waits leaves the pair for a person, whatever its amount and date",
       context do
    # The documents, and what one linked transfer has paid of them together.
    cases = [
      settled: {[%{amount: "-2", skip_invoicing: true}], nil},
      paid_very_late: {[%{issue_date: ~D[2025-09-25], due_date: ~D[2025-10-09]}], nil},
      in_instalments: {[%{amount: "-2"}], nil},
      in_one_transfer: {[%{amount: "-0.6"}, %{amount: "-0.4"}], nil},
      half_paid: {[%{amount: "-2", issue_date: ~D[2025-08-01]}], "-1"},
      half_paid_together: {[%{amount: "-1.5"}, %{amount: "-2"}], "-2.5"},
      paid: {[%{amount: "-2", issue_date: ~D[2025-08-01]}], "-2"},
      paid_together: {[%{amount: "-1.5"}, %{amount: "-2"}], "-3.5"}
    ]

    pairs =
      for {{name, {others, paid}}, index} <- Enum.with_index(cases) do
        amount = &Decimal.mult(Decimal.new(&1), 3 ** index * 100)
        seller = %{seller: "Seller #{name}", seller_display_name: "Seller #{name}"}
        invoice = cost!(context, Map.put(seller, :amount, amount.("-1")))

        others =
          for other <- others,
              do:
                cost!(
                  context,
                  seller |> Map.merge(other) |> Map.update(:amount, amount.("-1"), amount)
                )

        if paid, do: pay!(others, amount.(paid), context)

        payment = transfer!(context, amount.("-1"), %{creditor_name: "Seller #{name}"})
        {name, invoice, payment}
      end

    link(context)

    assert linked_cases(pairs, context) == [:settled, :paid, :paid_together]
  end

  test "a payment of another amount is left for a person, and competes with one of the same",
       context do
    invoice = cost!(context, %{amount: Decimal.new("-100")})
    another_amount = transfer!(context, Decimal.new("-103"), %{})

    link(context)
    assert linked(invoice, context) == []

    payment = transfer!(context, Decimal.new("-100"), %{})
    link(context)
    assert linked(invoice, context) == []

    Ash.Seed.update!(another_amount, %{skip_invoicing: true})
    link(context)
    assert linked(invoice, context) == [payment.id]
  end

  test "a payment made twice is left for a person, though the first one is linked", context do
    account = "61109010140000071219812874"

    cases = [
      alone: nil,
      last_month: %{booking_date: ~D[2025-12-12]},
      same_name: %{},
      same_account: %{creditor_name: "Jan", creditor_account: "PL" <> account}
    ]

    pairs =
      for {{name, twin}, index} <- Enum.with_index(cases) do
        amount = Decimal.new(3 ** index * -100)

        invoice =
          cost!(context, %{
            seller: "Seller #{name}",
            seller_display_name: "Seller #{name}",
            amount: amount
          })

        payee = %{
          creditor_name: "Seller #{name}",
          creditor_account: if(name == :same_account, do: account)
        }

        payment = transfer!(context, amount, payee)

        if twin,
          do: transfer!(context, amount, payee |> Map.merge(twin) |> Map.put(:skip_invoicing, true))

        {name, invoice, payment}
      end

    link(context)
    assert linked_cases(pairs, context) == [:alone, :last_month]
  end

  test "nothing is linked when the invoice or the payment changed meanwhile", context do
    invoice = cost!(context, %{})
    payment = transfer!(context, Decimal.new("-100"), %{})

    for {record, change} <- [
          {invoice, %{skip_invoicing: true}},
          {payment, %{skip_invoicing: true}},
          {invoice, %{amount: Money.new!("PLN", "-150")}}
        ] do
      meanwhile(context, fn -> Ash.Seed.update!(record, change) end)
      assert linked(invoice, context) == []
      record |> Map.merge(change) |> Ash.Seed.update!(Map.take(record, Map.keys(change)))
    end

    meanwhile(context, fn ->
      Core.snooze_inbox_item!(Refusals.inbox_id(invoice, payment), nil, scope: context.admin)
    end)

    assert linked(invoice, context) == []
  end

  test "a sales invoice KSeF refused meanwhile is not linked", context do
    invoice = sale!(context, %{})
    payment = transfer!(context, Decimal.new("123"), %{debtor_name: "Buyer Sp. z o.o."})

    meanwhile(context, fn -> Ash.Seed.update!(invoice, %{locked_at: nil}) end)
    assert linked(invoice, context) == []

    Ash.Seed.update!(%{invoice | locked_at: nil}, %{locked_at: invoice.locked_at})
    link(context)
    assert linked(invoice, context) == [payment.id]
  end

  test "recording writes each pair once and links nothing", context do
    invoice = cost!(context, %{})
    payment = transfer!(context, Decimal.new("-100"), %{})

    for _run <- 1..2,
        do: InvoiceMatching.settle_only_fitting(context.matcher, :record, ~D[2026-01-01])

    assert [pair] = Invoicing.list_only_fitting_pairs!(scope: context.matcher)

    assert {pair.invoice_kind, pair.invoice_id, pair.transaction_id} ==
             {:cost, invoice.id, payment.id}

    assert pair.score > 0.95
    assert linked(invoice, context) == []
  end

  test "the hourly matching is followed by a job for these pairs", context do
    job = %{name: "only_fitting", organization_id: context.tenant}

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert :ok = perform_job(MatchingWorker, %{job | name: "match_organization"})
      scheduled_at = DateTime.shift(DateTime.utc_now(), minute: 5)
      assert_enqueued(worker: MatchingWorker, args: job, scheduled_at: scheduled_at)
      assert :ok = perform_job(MatchingWorker, job)
    end)
  end

  test "documents are of one counterparty when anything that identifies it agrees" do
    cost =
      &struct!(
        CostInvoice,
        Map.merge(Map.from_keys(CounterpartyIdentity.load(CostInvoice), nil), &1)
      )

    sale =
      &struct!(
        SalesInvoice,
        Map.merge(Map.from_keys(CounterpartyIdentity.load(SalesInvoice), nil), &1)
      )

    same? = &CounterpartyIdentity.same?(CounterpartyIdentity.of(&1), CounterpartyIdentity.of(&2))
    person = %{buyer_given_name: "Jan", buyer_surname: "Kowalski"}

    for {invoice, other} <- [
          {cost.(%{seller: "Acme Sp. z o.o."}), cost.(%{seller: "Old", effective_seller: "ACME"})},
          {cost.(%{seller_nip: "PL 526-025-02-74"}), cost.(%{seller_nip: "1", effective_seller_nip: "5260250274"})},
          {cost.(%{account_number: "PL61109010140000071219812874"}),
           cost.(%{account_number: "61 1090 1014 0000 0712 1981 2874"})},
          {cost.(%{seller_email: "Biuro@acme.pl"}), cost.(%{seller_email: "biuro@acme.pl "})},
          {cost.(%{counterparty_id: "one"}), cost.(%{counterparty_id: "one"})},
          {sale.(person), sale.(Map.put(person, :buyer_display_name, "Jan (gym)"))},
          {sale.(%{buyer_pesel: "02070803628"}), sale.(%{effective_buyer_pesel: "02070803628"})},
          {sale.(%{counterparty_id: "one"}), sale.(%{effective_counterparty_id: "one"})},
          {sale.(%{buyer_id: "5260250274"}), sale.(%{effective_buyer_id: "PL5260250274"})}
        ] do
      assert same?.(invoice, other)
    end

    refute same?.(
             cost.(%{seller: "Acme", seller_email: ""}),
             cost.(%{seller: "Zenith", seller_email: ""})
           )

    refute same?.(sale.(%{}), sale.(%{}))
  end

  test "a waiting invoice of anybody for the same amount competes, however unlike the payment",
       context do
    invoice = cost!(context, %{})

    other =
      cost!(context, %{
        seller: "Zenith GmbH",
        seller_display_name: "Zenith",
        due_date: ~D[2026-03-01]
      })

    payment = transfer!(context, Decimal.new("-100"), %{})

    link(context)
    assert linked(invoice, context) == []

    Ash.Seed.update!(other, %{amount: Money.new!("PLN", "-100.01")})
    link(context)
    assert linked(invoice, context) == [payment.id]
  end

  test "an invoice a person refused for the payment still competes for it", context do
    alone = cost!(context, %{amount: Decimal.new("-900")})
    refused_payment = transfer!(context, Decimal.new("-900"), %{})
    Core.snooze_inbox_item!(Refusals.inbox_id(alone, refused_payment), nil, scope: context.admin)

    [refused, other] =
      for name <- ["Supplier Jan", "Supplier Ewa"],
          do: cost!(context, %{seller: name, seller_display_name: name})

    payment = transfer!(context, Decimal.new("-100"), %{creditor_name: "Supplier"})
    Core.snooze_inbox_item!(Refusals.inbox_id(refused, payment), nil, scope: context.admin)

    link(context)
    assert linked(other, context) == []
    assert linked(alone, context) == []

    # Once the refused one is settled elsewhere, a single choice is left.
    Ash.Seed.update!(refused, %{skip_invoicing: true})
    link(context)
    assert linked(other, context) == [payment.id]
  end

  test "a transfer to another seller's account is left for a person, also without a NIP",
       context do
    account = "61109010140000071219812874"

    cost!(context, %{
      seller: "Acme Studio Ewa",
      seller_nip: "5260250274",
      account_number: account,
      amount: Decimal.new("-900"),
      skip_invoicing: true
    })

    invoice = cost!(context, %{seller: "Acme Studio Jan", seller_display_name: "Acme Studio Jan"})

    payment =
      transfer!(context, Decimal.new("-100"), %{
        creditor_name: "Acme Studio Ewa",
        creditor_account: account
      })

    link(context)
    assert linked(invoice, context) == []

    # The invoice gives that account itself.
    Ash.Seed.update!(invoice, %{account_number: "PL" <> account})
    link(context)
    assert linked(invoice, context) == [payment.id]
  end

  test "a transfer to another seller's account is left for a person, unless it is a factor's",
       context do
    account = "61109010140000071219812874"

    other =
      cost!(context, %{
        seller: "Acme Studio Ewa",
        seller_nip: "5260250274",
        account_number: account,
        amount: Decimal.new("-900"),
        skip_invoicing: true
      })

    invoice =
      cost!(context, %{
        seller: "Acme Studio Jan",
        seller_display_name: "Acme Studio Jan",
        seller_nip: "7740001454"
      })

    payment =
      transfer!(context, Decimal.new("-100"), %{
        creditor_name: "Acme Studio",
        creditor_account: account
      })

    link(context)
    assert linked(invoice, context) == []

    Ash.Seed.update!(other, %{account_is_factors: true})
    link(context)
    assert linked(invoice, context) == [payment.id]
  end

  test "a likely sale is linked unless another document of the buyer for the amount is there",
       context do
    cases = [
      alone: fn _sale -> :ok end,
      paid_on_issue: fn sale -> %{issue_date: ~D[2026-01-14]} |> sale.() |> expect_payment!() end,
      advance: fn sale -> sale.(%{issue_date: ~D[2026-01-14], ksef_invoice_kind: :advance}) end,
      another_display_name: fn sale ->
        sale.(%{buyer_display_name: "Branch", skip_invoicing: true})
      end,
      draft: fn sale -> sale.(%{invoice_number: nil, issue_date: nil, locked_at: nil}) end,
      old_draft: fn sale ->
        sale.(%{invoice_number: nil, issue_date: ~D[2025-06-01], locked_at: nil, net: 7})
      end,
      pro_forma: fn sale -> %{skip_invoicing: true, net: 7} |> sale.() |> pro_forma!(%{}) end,
      invoiced_pro_forma: fn sale ->
        other = sale.(%{skip_invoicing: true, net: 7})
        pro_forma!(other, %{sales_invoice_id: other.id})
      end,
      another_name: fn sale -> sale.(%{buyer_full_name: "Renamed", skip_invoicing: true}) end,
      cancelled: fn sale ->
        cancelled = sale.(%{issue_date: ~D[2025-12-10], skip_invoicing: true})

        sale.(%{
          ksef_invoice_kind: :kor,
          corrected_invoice_id: cancelled.id,
          ksef_number: "KSEF-CANCELLATION",
          net: 0
        })
      end
    ]

    pairs =
      for {{name, others}, index} <- Enum.with_index(cases) do
        net = 2 ** index * 100
        buyer = %{buyer_full_name: "Buyer #{name}", buyer_id: "123456#{index}X", net: net}
        sale = &sale!(context, Map.merge(buyer, &1))
        invoice = sale.(%{})
        others.(sale)

        payment =
          transfer!(context, Decimal.mult(net, Decimal.new("1.23")), %{
            debtor_name: "Buyer #{name}"
          })

        {name, invoice, payment}
      end

    link(context)

    assert linked_cases(pairs, context) == [:alone, :invoiced_pro_forma]
  end

  test "a pro forma of anybody for the same amount competes, until an invoice is made from it",
       context do
    invoice = sale!(context, %{})
    payment = transfer!(context, Decimal.new("123"), %{debtor_name: "Buyer Sp. z o.o."})
    other = sale!(context, %{buyer_full_name: "Zenith GmbH", net: 7, skip_invoicing: true})
    pro_forma = pro_forma!(other, %{amount: Money.new!("PLN", "123")})

    link(context)
    assert linked(invoice, context) == []

    Ash.Seed.update!(pro_forma, %{sales_invoice_id: other.id})
    link(context)
    assert linked(invoice, context) == [payment.id]
  end

  test "a sales invoice waits its hour from the moment it was issued, not drafted", context do
    invoice = sale!(context, %{locked_at: DateTime.utc_now(:second)})
    payment = transfer!(context, Decimal.new("123"), %{debtor_name: "Buyer Sp. z o.o."})

    link(context)
    assert linked(invoice, context) == []

    # Not in KSeF yet, or refused there.
    invoice = Ash.Seed.update!(invoice, %{locked_at: nil})
    link(context)
    assert linked(invoice, context) == []

    # Imported later than it was issued.
    imported = %{locked_at: hours_ago(2), inserted_at: DateTime.utc_now(:second)}
    invoice = Ash.Seed.update!(invoice, imported)
    link(context)
    assert linked(invoice, context) == []

    Ash.Seed.update!(invoice, %{inserted_at: hours_ago(48)})
    link(context)
    assert linked(invoice, context) == [payment.id]
  end

  test "a waiting transfer for several invoices competes, though only a person links it",
       context do
    nip = Core.get_organization!(context.tenant, scope: context.admin).nip
    number = nip <> "-20260110-6310EC800000-DA"
    invoice = sale!(context, %{ksef_number: number})
    payment = transfer!(context, Decimal.new("123"), %{debtor_name: "Buyer Sp. z o.o."})

    collective =
      transfer!(context, Decimal.new("123"), %{
        debtor_name: "Another payer",
        remittance_information_unstructured: number <> " " <> nip <> "-20260111-62EAFD400000-B3"
      })

    link(context)
    assert linked(invoice, context) == []

    skipped = Ash.Seed.update!(payment, %{skip_invoicing: true})
    link(context)
    assert linked(invoice, context) == []

    Ash.Seed.update!(skipped, %{skip_invoicing: false})
    Ash.Seed.update!(collective, %{skip_invoicing: true})
    link(context)
    assert linked(invoice, context) == [payment.id]
  end

  defp choose(pairs, since \\ ~D[2026-01-01]), do: OnlyFitting.choose(pairs, since)

  defp subscription(id) do
    %CostInvoice{
      id: id,
      seller: "Acme Sp. z o.o.",
      seller_display_name: "Acme",
      invoice_identifier: "ABC-#{id}",
      issue_date: ~D[2026-12-01],
      due_date: ~D[2026-12-01],
      inserted_at: hours_ago(2),
      effective_amount: Money.new!("PLN", "-49.00")
    }
  end

  defp subscription_payment(id, booking_date) do
    %Transaction{
      id: id,
      creditor_name: "ACME SUBSCRIPTION",
      booking_date: booking_date,
      amount: Money.new!("PLN", "-49.00")
    }
  end

  defp link(context), do: assert(InvoiceMatching.settle_only_fitting(context.matcher, :link, ~D[2026-01-01]) == :ok)

  # Runs `fun` between the pass's reads and the link, right after the lock on the payment.
  defp meanwhile(context, fun) do
    handler = {__MODULE__, make_ref()}
    Process.put(:meanwhile, fun)
    :telemetry.attach(handler, [:firmowid, :repo, :query], &__MODULE__.after_lock/4, nil)
    link(context)
    :telemetry.detach(handler)
    assert Process.get(:meanwhile) == nil
  end

  def after_lock(_event, _measurements, %{query: query}, _config) do
    if query =~ "FOR UPDATE" and query =~ ~s("transactions"),
      do: (Process.delete(:meanwhile) || fn -> :ok end).()
  end

  defp linked(invoice, context),
    do: invoice |> Ash.load!(:transactions, scope: context.admin) |> Map.fetch!(:transactions) |> Enum.map(& &1.id)

  defp linked_cases(pairs, context),
    do: for({name, invoice, payment} <- pairs, linked(invoice, context) == [payment.id], do: name)

  defp hours_ago(hours), do: DateTime.shift(DateTime.utc_now(:second), hour: -hours)

  defp cost!(context, attrs) do
    attrs =
      Map.merge(
        %{
          seller: "Supplier Sp. z o.o.",
          seller_display_name: "Supplier",
          invoice_identifier: "CI/#{System.unique_integer([:positive])}",
          sale_date: ~D[2026-01-10],
          issue_date: ~D[2026-01-10],
          due_date: ~D[2026-01-12],
          inserted_at: hours_ago(2),
          amount: Decimal.new("-100"),
          organization_id: context.tenant
        },
        attrs
      )

    Ash.Seed.seed!(CostInvoice, %{attrs | amount: Money.new!("PLN", attrs.amount)})
  end

  defp sale!(context, attrs) do
    {net, attrs} = Map.pop(attrs, :net, 100)

    invoice =
      Ash.Seed.seed!(
        SalesInvoice,
        Map.merge(
          %{
            invoice_number: "FV/#{System.unique_integer([:positive])}",
            buyer_full_name: "Buyer Sp. z o.o.",
            buyer_type: :company,
            seller_display_name: "Our Company",
            sale_date: ~D[2026-01-10],
            issue_date: ~D[2026-01-10],
            due_date: ~D[2026-01-24],
            inserted_at: hours_ago(48),
            locked_at: hours_ago(2),
            payment_method: :transfer,
            currency: "PLN",
            organization_id: context.tenant
          },
          attrs
        )
      )

    Ash.Seed.seed!(SalesInvoiceItem, %{
      sales_invoice_id: invoice.id,
      name: "Service",
      index: 0,
      quantity: Decimal.new(1),
      unit: "pcs",
      unit_price: Decimal.new(net),
      vat_rate: "23",
      organization_id: context.tenant
    })

    invoice
  end

  defp pro_forma!(invoice, attrs) do
    Ash.Seed.seed!(
      ProFormaInvoice,
      Map.merge(
        %{
          number: "PRO/#{invoice.invoice_number}",
          invoice_type: :poland,
          issue_date: ~D[2026-01-08],
          due_date: ~D[2026-01-22],
          currency: "PLN",
          amount: Money.new!("PLN", "8.61"),
          buyer_type: :company,
          buyer_full_name: invoice.buyer_full_name,
          items: [],
          organization_id: invoice.organization_id
        },
        attrs
      )
    )
  end

  defp pay!(invoices, amount, context) do
    payment = transfer!(context, amount, %{creditor_name: "Paid", booking_date: ~D[2025-12-01]})

    for invoice <- invoices do
      Ash.Seed.seed!(CostInvoiceTransaction, %{
        cost_invoice_id: invoice.id,
        transaction_id: payment.id,
        organization_id: context.tenant
      })
    end
  end

  defp expect_payment!(invoice) do
    expected =
      Ash.Seed.seed!(ExpectedTransaction, %{
        date: ~D[2026-01-14],
        amount: Money.new!("PLN", "1"),
        description: "Payment",
        organization_id: invoice.organization_id
      })

    Ash.Seed.seed!(SalesInvoiceExpectedTransaction, %{
      sales_invoice_id: invoice.id,
      expected_transaction_id: expected.id,
      organization_id: invoice.organization_id
    })
  end

  defp transfer!(context, amount, attrs) do
    unique = System.unique_integer([:positive])

    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          transaction_id: "TX-FIT-#{unique}",
          internal_transaction_id: "INT-TX-FIT-#{unique}",
          creditor_name: "Supplier",
          debtor_name: "Our Company",
          amount: Money.new!("PLN", amount),
          booking_date: ~D[2026-01-12],
          value_date: ~D[2026-01-12],
          remittance_information_unstructured: "Payment",
          bank_account_id: context.account_id,
          organization_id: context.tenant
        },
        attrs
      )
    )
  end
end
