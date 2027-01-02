defmodule Firmowid.Invoicing.Services.CollectivePaymentTest do
  use Firmowid.DataCase, async: false

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures, only: [seed_sales_invoice!: 2]
  import Firmowid.Ksef.KsefTestHelpers, only: [connect_to_ksef_test!: 1, jwt: 1]

  alias Firmowid.Core
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.HistoryReconciliation
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.CollectivePayment
  alias Firmowid.Ksef.Credential
  alias Firmowid.Ksef.Workers.SessionWorker
  alias Firmowid.Ksef.Workers.SubmissionWorker
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  @moduletag capture_log: true

  @identifier "1234563218-IZ202701-65ED02180000-E7"

  setup do
    admin = admin_fixture()
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}
    on_exit(fn -> Cachex.clear(:ksef) end)

    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{nip: "1234563218"})

    %{scope: scope, account: bank_account_fixture!(admin)}
  end

  describe "a transfer imported from the bank" do
    setup %{scope: scope} do
      Ash.Seed.seed!(Credential, %{
        organization_id: scope.tenant,
        credentials: "token",
        auth_type: :token,
        status: :working
      })

      Cachex.put(:ksef, {:access_token, scope.tenant}, jwt(300))
      :ok
    end

    test "settles every invoice KSeF lists, however the bank broke the identifier", context do
      first = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      second = invoice!("1234563218-20270105-62EAFD400000-B3", "200.00", context)
      other = invoice!("1234563218-20270106-62EAFD400000-B4", "300.00", context)
      list_in_ksef!([%{"ksefNumber" => second.ksef_number}, %{"ksefNumber" => first.ksef_number}])

      transfer = transfer!("Zapłata 1234563218-IZ202701 | -65ed0218 0000-e7", "369.00", context)
      match!(context)

      assert linked(transfer, context) == Enum.sort([first.id, second.id])
      assert status(other, context) == :pending

      assert %{source: :collective_identifier} =
               Ash.load!(first, [transaction_match: %{transaction_id: transfer.id}], scope: context.scope).transaction_match

      # Someone undoes it, as the transaction page does. The next pass must not settle it again.
      for invoice <- [first, second],
          do: Invoicing.disconnect_sales_invoice_transactions!(invoice, [transfer.id], scope: context.scope)

      match!(context)
      assert linked(transfer, context) == []
    end

    test "settles invoices named by their KSeF numbers without asking KSeF", context do
      Req.Test.stub(:ksef_api, fn _conn -> flunk("KSeF was asked") end)
      first = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      second = invoice!("1234563218-20270105-62EAFD400000-B3", "200.00", context)

      transfer =
        transfer!(
          "#{first.ksef_number} #{String.replace(second.ksef_number, "-", "")}",
          "369.00",
          context
        )

      match!(context)

      assert linked(transfer, context) == Enum.sort([first.id, second.id])
    end

    test "keeps how much it pays of each invoice it settles", context do
      first = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      second = invoice!("1234563218-20270105-62EAFD400000-B3", "200.00", context)
      list_in_ksef!([%{"ksefNumber" => first.ksef_number}, %{"ksefNumber" => second.ksef_number}])

      transfer = transfer!(@identifier, "369.00", context)
      match!(context)

      assert parts(transfer, context) == %{
               first.id => Money.new!(:PLN, "123.00"),
               second.id => Money.new!(:PLN, "246.00")
             }
    end

    test "settles the invoices also when the payer stated the amount of only one", context do
      first = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      second = invoice!("1234563218-20270105-62EAFD400000-B3", "200.00", context)

      list_in_ksef!([
        %{"ksefNumber" => first.ksef_number},
        %{
          "ksefNumber" => second.ksef_number,
          "payment" => %{"amount" => 246, "currency" => "PLN"}
        }
      ])

      transfer = transfer!(@identifier, "369.00", context)
      match!(context)

      assert linked(transfer, context) == Enum.sort([first.id, second.id])
    end

    test "settles the invoices whole, also the one with a stated amount, when another awaits its history",
         context do
      first = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      second = invoice!("1234563218-20270105-62EAFD400000-B3", "200.00", context)
      Ash.Seed.update!(first, %{awaiting_history_reconciliation: true})
      list_in_ksef!([%{"ksefNumber" => first.ksef_number}, payment(second, 246)])

      transfer = transfer!(@identifier, "369.00", context)
      match!(context)

      assert parts(transfer, context) == %{first.id => nil, second.id => nil}
    end

    test "settles the invoices whole, also the one with a stated amount, when another is cancelled",
         context do
      paid = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      cancelled = invoice!("1234563218-20270105-62EAFD400000-B3", "200.00", context)

      invoice!("1234563218-20270107-62EAFD400000-C1", "0.00", context, %{
        ksef_invoice_kind: :kor,
        corrected_invoice_id: cancelled.id
      })

      list_in_ksef!([payment(paid, 123), %{"ksefNumber" => cancelled.ksef_number}])

      transfer = transfer!(@identifier, "123.00", context)
      match!(context)

      assert parts(transfer, context) == %{paid.id => nil, cancelled.id => nil}
    end

    test "keeps the split the payer stated when one of the invoices awaits its history",
         context do
      first = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      second = invoice!("1234563218-20270105-62EAFD400000-B3", "200.00", context)
      Ash.Seed.update!(first, %{awaiting_history_reconciliation: true})
      list_in_ksef!([payment(first, 123), payment(second, 100.5)])

      transfer = transfer!(@identifier, "223.50", context)
      match!(context)

      assert parts(transfer, context) == %{
               first.id => Money.new!(:PLN, "123"),
               second.id => Money.new!(:PLN, "100.5")
             }
    end

    test "settles the invoices whole when one of them has nothing to pay or awaits its history",
         context do
      paid = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      cancelled = invoice!("1234563218-20270105-62EAFD400000-B3", "200.00", context)

      invoice!("1234563218-20270107-62EAFD400000-C1", "0.00", context, %{
        ksef_invoice_kind: :kor,
        corrected_invoice_id: cancelled.id
      })

      transfer = transfer!("#{paid.ksef_number} #{cancelled.ksef_number}", "123.00", context)

      imported =
        for {number, net} <- [
              {"1234563218-20270108-6310EC800000-D1", "300.00"},
              {"1234563218-20270109-6310EC800000-D2", "400.00"}
            ] do
          number
          |> invoice!(net, context)
          |> Ash.Seed.update!(%{awaiting_history_reconciliation: true})
        end

      earlier = transfer!(Enum.map_join(imported, " ", & &1.ksef_number), "861.00", context)
      match!(context)

      assert parts(transfer, context) == %{paid.id => nil, cancelled.id => nil}
      assert parts(earlier, context) == Map.new(imported, &{&1.id, nil})
    end

    test "pays the invoices due the earliest first when the payer states no amounts", context do
      later =
        "1234563218-20270104-6310EC800000-DA"
        |> invoice!("100.00", context)
        |> Ash.Seed.update!(%{due_date: ~D[2027-01-05]})

      earlier =
        "1234563218-20270105-62EAFD400000-B3"
        |> invoice!("200.00", context)
        |> Ash.Seed.update!(%{due_date: ~D[2026-12-29]})

      list_in_ksef!([
        %{"ksefNumber" => later.ksef_number},
        %{"ksefNumber" => earlier.ksef_number}
      ])

      transfer = transfer!(@identifier, "300.00", context)
      match!(context)

      assert {:ok, proposal} = CollectivePayment.propose(transfer, context.scope)

      assert CollectivePayment.links(proposal) == [
               {:sales, earlier.id, Money.new!(:PLN, "246.00")},
               {:sales, later.id, Money.new!(:PLN, "54.00")}
             ]
    end

    test "waits for a person when it pays less, and asks KSeF once", context do
      invoice = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      second = invoice!("1234563218-20270105-62EAFD400000-B3", "200.00", context)

      list_in_ksef!([
        %{
          "ksefNumber" => invoice.ksef_number,
          "payment" => %{"amount" => 50.25, "currency" => "PLN"}
        },
        %{"ksefNumber" => second.ksef_number}
      ])

      transfer = transfer!("Rata #{@identifier}", "296.25", context)
      match!(context)
      Req.Test.stub(:ksef_api, fn _conn -> flunk("KSeF was asked again") end)
      match!(context)

      assert linked(transfer, context) == []
      assert {:ok, proposal} = CollectivePayment.propose(transfer, context.scope)
      assert proposal.difference == Money.new!(:PLN, "-72.75")

      assert Enum.map(proposal.lines, &{&1.due, &1.paid}) == [
               {Money.new!(:PLN, "123.00"), Money.new!(:PLN, "50.25")},
               {Money.new!(:PLN, "246.00"), nil}
             ]
    end

    test "is split by itself when the payer stated every amount and they add up to it", context do
      first = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      second = invoice!("1234563218-20270105-62EAFD400000-B3", "200.00", context)

      payment =
        &%{"ksefNumber" => &1.ksef_number, "payment" => %{"amount" => &2, "currency" => "PLN"}}

      list_in_ksef!([payment.(first, 123), payment.(second, 100.5)])

      earlier = transfer!(@identifier, "223.50", context)
      Ash.Seed.update!(earlier, %{booking_date: ~D[2026-12-27]})
      match!(context)
      assert linked(earlier, context) == []

      Ash.Seed.update!(earlier, %{
        amount: Money.new!(:PLN, "223.51"),
        booking_date: LocalDate.today()
      })

      match!(context)
      assert linked(earlier, context) == []

      transfer = transfer!(@identifier, "223.50", context)
      match!(context)

      assert linked(transfer, context) == Enum.sort([first.id, second.id])
      assert {status(first, context), status(second, context)} == {:matched, :pending}

      left = Ash.load!(second, :outstanding_amount, scope: context.scope).outstanding_amount
      assert Money.equal?(left, Money.new!(:PLN, "145.50"))
    end

    test "waits when Firmowid lacks a listed invoice", context do
      invoice = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      unknown = "1234563218-20270105-62EAFD400000-B3"
      list_in_ksef!([%{"ksefNumber" => unknown}, %{"ksefNumber" => invoice.ksef_number}])

      transfer = transfer!(@identifier, "123.00", context)
      match!(context)

      assert linked(transfer, context) == []

      assert {:ok, %{unresolved: [^unknown], difference: nil}} =
               CollectivePayment.propose(transfer, context.scope)
    end

    test "stays unmatched when KSeF does not give a whole list", context do
      invoice = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      list_in_ksef!([%{"ksefNumber" => invoice.ksef_number}], "next-page")

      transfer = transfer!("#{@identifier} #{invoice.ksef_number}", "123.00", context)
      match!(context)

      assert linked(transfer, context) == []
      assert CollectivePayment.propose(transfer, context.scope) == :none
    end

    test "does not hold up other transfers when KSeF is down, and is settled once it answers",
         context do
      first = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      second = invoice!("1234563218-20270105-62EAFD400000-B3", "200.00", context)
      other = invoice!("1234563218-20270106-62EAFD400000-B4", "300.00", context)
      Req.Test.stub(:ksef_api, &Req.Test.transport_error(&1, :timeout))

      collective = transfer!(@identifier, "369.00", context)

      single =
        other.ksef_number
        |> transfer!("369.00", context)
        |> Ash.Seed.update!(%{debtor_name: "Acme Sp. z o.o."})

      match!(context)

      assert linked(collective, context) == []
      assert linked(single, context) == [other.id]

      list_in_ksef!([%{"ksefNumber" => first.ksef_number}, %{"ksefNumber" => second.ksef_number}])
      match!(context)

      assert linked(collective, context) == Enum.sort([first.id, second.id])
    end

    test "does not stop the matching of other transfers when it fails", context do
      named = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      other = invoice!("1234563218-20270106-62EAFD400000-B4", "300.00", context)

      list_in_ksef!([
        %{
          "ksefNumber" => named.ksef_number,
          "payment" => %{"amount" => "unreadable", "currency" => "PLN"}
        }
      ])

      collective = transfer!(@identifier, "123.00", context)

      single =
        other.ksef_number
        |> transfer!("369.00", context)
        |> Ash.Seed.update!(%{debtor_name: "Acme Sp. z o.o."})

      assert {:error, %InvoiceMatching.PassError{count: 1}} =
               context |> matcher() |> InvoiceMatching.match_sales_invoices()

      assert linked(collective, context) == []
      assert linked(single, context) == [other.id]
    end

    test "leaves the invoices it names to matching when the imported history is reconciled",
         context do
      first = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      second = invoice!("1234563218-20270105-62EAFD400000-B3", "200.00", context)

      for invoice <- [first, second],
          do: Ash.Seed.update!(invoice, %{awaiting_history_reconciliation: true})

      transfer = transfer!("#{first.ksef_number} #{second.ksef_number}", "300.00", context)
      HistoryReconciliation.reconcile(context.scope.tenant, 100)

      assert linked(transfer, context) == []
      assert Enum.map([first, second], &status(&1, context)) == [:pending, :pending]
    end

    test "keeps the amount KSeF states when the title also names the correction of the invoice",
         context do
      invoice = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      correction = "1234563218-20270107-62EAFD400000-C1"

      invoice!(correction, "100.00", context, %{
        ksef_invoice_kind: :kor,
        corrected_invoice_id: invoice.id
      })

      list_in_ksef!([
        %{
          "ksefNumber" => invoice.ksef_number,
          "payment" => %{"amount" => 50, "currency" => "PLN"}
        }
      ])

      transfer = transfer!("#{@identifier} #{correction}", "123.00", context)
      match!(context)

      assert linked(transfer, context) == []
    end

    test "asks KSeF once in a pass, however many transfers name the identifier", context do
      test = self()

      Req.Test.stub(:ksef_api, fn conn ->
        send(test, :asked)
        Req.Test.transport_error(conn, :timeout)
      end)

      transfer!(@identifier, "100.00", context)
      transfer!(@identifier, "200.00", context)
      match!(context)

      assert_received :asked
      refute_received :asked
    end

    test "does not ask KSeF about an old transfer", context do
      Req.Test.stub(:ksef_api, fn _conn -> flunk("KSeF was asked") end)
      old = Date.add(LocalDate.today(), -31)

      transfer =
        @identifier |> transfer!("123.00", context) |> Ash.Seed.update!(%{booking_date: old})

      assert CollectivePayment.fetch([transfer], matcher(context)) == :ok
    end

    test "waits when KSeF knows no invoices under the identifier", context do
      first = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      second = invoice!("1234563218-20270105-62EAFD400000-B3", "200.00", context)
      list_in_ksef!([])

      transfer =
        transfer!("#{@identifier} #{first.ksef_number} #{second.ksef_number}", "369.00", context)

      match!(context)

      assert linked(transfer, context) == []
    end

    test "does not wait behind an identifier KSeF refuses", context do
      invoice = invoice!("1234563218-20270104-6310EC800000-DA", "100.00", context)
      refused = "1234563218-IZ202701-62EAFD400000-00"

      Req.Test.stub(:ksef_api, fn conn ->
        if conn.body_params == %{"collectiveIdentifierNumbers" => [refused]},
          do: conn |> Plug.Conn.put_status(404) |> Req.Test.json(%{}),
          else: Req.Test.json(conn, %{"invoices" => [%{"ksefNumber" => invoice.ksef_number}]})
      end)

      transfers =
        [_refused, next] = Enum.map([refused, @identifier], &transfer!(&1, "123.00", context))

      assert CollectivePayment.fetch(transfers, matcher(context)) == :ok
      assert {:ok, %{unresolved: []}} = CollectivePayment.propose(next, context.scope)
    end

    test "is collective only when it comes in and names more than one invoice of the company",
         context do
      number = "1234563218-20270104-6310EC800000-DA"

      transfers =
        for {title, amount} <- [
              {"Zapłata za FV/1/2027", "123.00"},
              {"#{number} #{number}", "123.00"},
              {@identifier, "-123.00"},
              {"1111111111-IZ202701-65ED02180000-E7", "123.00"},
              {"1111111111-20270104-6310EC800000-DA 1111111111-20270105-62EAFD400000-B3", "123.00"}
            ],
            do: transfer!(title, amount, context)

      assert CollectivePayment.split(transfers, matcher(context)) == {[], transfers}
    end
  end

  test "does not ask KSeF for a company that is not connected to it",
       context do
    Req.Test.stub(:ksef_api, fn _conn -> flunk("KSeF was asked") end)
    transfer = transfer!(@identifier, "123.00", context)

    assert CollectivePayment.fetch([transfer], matcher(context)) == :ok
    assert CollectivePayment.propose(transfer, context.scope) == :none
  end

  # KSeF test accepts a self-signed company seal for any valid NIP.
  @tag external: :keyless
  @tag timeout: 240_000
  test "reads an identifier created in the KSeF test environment", %{scope: scope} = context do
    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{address: "ul. Testowa 1, 00-001 Warszawa"})

    connect_to_ksef_test!(scope)

    [first, second] = Enum.map(["100.00", "200.00"], &issue_in_ksef!(&1, scope))

    identifier =
      create_identifier!(
        [
          %{ksefNumber: first.ksef_number, payment: %{amount: 50.25, currency: "PLN"}},
          %{ksefNumber: second.ksef_number}
        ],
        scope
      )

    transfer = transfer!("Zapłata #{identifier}", "296.25", context)
    assert CollectivePayment.fetch([transfer], matcher(context)) == :ok
    assert {:ok, %{unresolved: []} = proposal} = CollectivePayment.propose(transfer, scope)

    assert Map.new(proposal.lines, &{&1.invoice.id, {&1.due, &1.paid}}) == %{
             first.id => {Money.new!(:PLN, "123.00"), Money.new!(:PLN, "50.25")},
             second.id => {Money.new!(:PLN, "246.00"), nil}
           }

    assert proposal.difference == Money.new!(:PLN, "-72.75")
  end

  defp transfer!(title, amount, %{scope: scope, account: account}) do
    Ash.Seed.seed!(Transaction, %{
      bank_account_id: account.id,
      organization_id: scope.tenant,
      amount: Money.new!(:PLN, amount),
      booking_date: LocalDate.today(),
      value_date: LocalDate.today(),
      remittance_information_unstructured: title
    })
  end

  defp matcher(%{scope: scope}), do: InvoiceMatching.matcher_scope(scope.tenant)

  defp match!(context), do: :ok = context |> matcher() |> InvoiceMatching.match_sales_invoices()

  defp linked(transfer, %{scope: scope}),
    do:
      transfer
      |> Ash.load!(:sales_invoices, scope: scope)
      |> Map.fetch!(:sales_invoices)
      |> Enum.map(& &1.id)
      |> Enum.sort()

  defp parts(transfer, %{scope: scope}),
    do:
      transfer
      |> Ash.load!(:sales_invoices_join_assoc, scope: scope)
      |> Map.fetch!(:sales_invoices_join_assoc)
      |> Map.new(&{&1.sales_invoice_id, &1.amount})

  defp status(invoice, %{scope: scope}),
    do: Ash.load!(invoice, :reconciliation_status, scope: scope).reconciliation_status

  defp invoice!(ksef_number, net, %{scope: scope}, attributes \\ %{}) do
    seed_sales_invoice!(
      Map.merge(
        %{
          invoice_number: "FV/#{next_number()}/2027",
          issue_date: Date.add(LocalDate.today(), -6),
          sale_date: Date.add(LocalDate.today(), -6),
          due_date: Date.add(LocalDate.today(), 8),
          currency: "PLN",
          invoice_type: :poland,
          ksef_invoice_kind: :vat,
          ksef_number: ksef_number,
          buyer_full_name: "Acme Sp. z o.o.",
          locked_at: DateTime.utc_now(:second),
          sales_invoice_items: [item(net)]
        },
        attributes
      ),
      scope: scope
    )
  end

  # Invoices due the same day are listed by their numbers, compared as text.
  defp next_number, do: [:positive, :monotonic] |> System.unique_integer() |> to_string() |> String.pad_leading(20, "0")

  defp item(net) do
    %{
      name: "Usługa",
      quantity: Decimal.new(1),
      unit: "szt.",
      unit_price: Decimal.new(net),
      vat_rate: "23"
    }
  end

  defp payment(invoice, amount),
    do: %{"ksefNumber" => invoice.ksef_number, "payment" => %{"amount" => amount, "currency" => "PLN"}}

  defp list_in_ksef!(invoices, continuation_token \\ nil) do
    Req.Test.stub(:ksef_api, fn conn ->
      assert conn.request_path =~ "/collective-identifiers/invoices"
      assert conn.body_params == %{"collectiveIdentifierNumbers" => [@identifier]}
      Req.Test.json(conn, %{"continuationToken" => continuation_token, "invoices" => invoices})
    end)
  end

  defp issue_in_ksef!(net, scope) do
    Oban.Testing.with_testing_mode(:manual, fn ->
      input = %{
        invoice_type: :poland,
        invoice_number: "FV/#{System.unique_integer([:positive])}/#{System.os_time(:second)}",
        sale_date: LocalDate.today(),
        due_date: Date.add(LocalDate.today(), 14),
        payment_method: :cash,
        currency: "PLN",
        buyer_type: :company,
        buyer_id: "1234563218",
        buyer_full_name: "Acme Sp. z o.o.",
        buyer_address: "ul. Przykładowa 1, 00-001 Warszawa",
        buyer_country: "PL",
        sales_invoice_items: [Map.put(item(net), :index, 0)]
      }

      {:ok, invoice} = Invoicing.issue_sales_invoice(%{input: input}, scope: scope)

      assert :ok = perform_submission("submit", invoice, 0)
      assert :ok = perform_submission("verify", invoice, 30)

      invoice = SalesInvoice.by_id!(invoice.id, scope: scope)
      assert invoice.ksef_number
      invoice
    end)
  end

  defp perform_submission(action, invoice, attempts_left) do
    [job] =
      all_enqueued(
        worker: SubmissionWorker,
        args: %{action: action, sales_invoice_id: invoice.id}
      )

    case perform_job(SubmissionWorker, job.args) do
      {:snooze, _seconds} when attempts_left > 0 ->
        Process.sleep(2_000)
        perform_submission(action, invoice, attempts_left - 1)

      result ->
        result
    end
  end

  # KSeF sometimes gives an invoice its number a moment before this endpoint finds it.
  @ksef_invoice_not_found 71_001

  defp create_identifier!(invoices, scope, attempts_left \\ 15) do
    {:ok, access_token} = SessionWorker.get_access_token(scope.tenant)

    response =
      Req.post!(Application.fetch_env!(:firmowid, :ksef)[:base_url] <> "/collective-identifiers",
        auth: {:bearer, access_token},
        json: %{invoices: invoices}
      )

    case response.body do
      %{
        "exception" => %{
          "exceptionDetailList" => [%{"exceptionCode" => @ksef_invoice_not_found} | _]
        }
      }
      when attempts_left > 0 ->
        Process.sleep(2_000)
        create_identifier!(invoices, scope, attempts_left - 1)

      _created_or_refused ->
        assert %{status: 201, body: %{"collectiveIdentifierNumber" => identifier}} = response
        identifier
    end
  end
end
