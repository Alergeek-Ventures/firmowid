defmodule Firmowid.Invoicing.InvoicingTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  # Only to receive the reports the application would send.
  # credo:disable-for-next-line Checks.RejectDirectSentrySdk
  alias Elixir.Sentry, as: SentrySDK
  alias Firmowid.Blobs.Blob
  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CostInvoiceTransaction
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Invoicing.Matching.RegressionPredictor
  alias Firmowid.Invoicing.RecommendationThresholds
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceExpectedTransaction
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.Scope

  defp scope_for(user) do
    %Scope{actor: user, tenant: user.member.organization_id}
  end

  describe "match_cost_invoice_to_transaction/3" do
    test "links an invoice uploaded for a transaction only above 90% and only once" do
      admin = admin_fixture()
      scope = InvoiceMatching.matcher_scope(admin.member.organization_id)
      bank_account = bank_account_fixture!(admin)
      invoice = uploaded_cost_invoice!(admin)
      payment = uploaded_invoice_payment!(admin, bank_account, %{})
      second_payment = uploaded_invoice_payment!(admin, bank_account, %{})

      weak_payment =
        uploaded_invoice_payment!(admin, bank_account, %{
          creditor_name: "Another Company S.A.",
          remittance_information_unstructured: "Order 77",
          booking_date: ~D[2026-02-20],
          value_date: ~D[2026-02-20]
        })

      # Scored, unlike a payment outside the matching window, but too weakly.
      assert [{_transaction, weak_score}] =
               InvoiceMatching.score_and_sort_transactions(
                 Invoicing.get_cost_invoice!(invoice.id, load: [:effective_amount], scope: scope),
                 Finances.list_transactions!(%{ids: [weak_payment.id]},
                   load: [:amount],
                   scope: scope
                 )
               )

      assert weak_score < 0.9

      assert InvoiceMatching.match_cost_invoice_to_transaction(invoice.id, weak_payment.id, scope) ==
               :ok

      assert linked_transaction_ids(invoice, scope) == []

      assert InvoiceMatching.match_cost_invoice_to_transaction(invoice.id, payment.id, scope) ==
               :ok

      assert linked_transaction_ids(invoice, scope) == [payment.id]

      assert InvoiceMatching.match_cost_invoice_to_transaction(
               invoice.id,
               second_payment.id,
               scope
             ) == :ok

      assert linked_transaction_ids(invoice, scope) == [payment.id]
    end

    test "leaves for a person what the title, the account or a refusal contradicts" do
      admin = admin_fixture()
      scope = InvoiceMatching.matcher_scope(admin.member.organization_id)
      bank_account = bank_account_fixture!(admin)
      other_account = "61109010140000071219812874"

      uploaded_cost_invoice!(admin, %{
        seller_nip: "5260250274",
        account_number: other_account,
        skip_invoicing: true
      })

      upload = fn number, payment_attrs ->
        invoice =
          uploaded_cost_invoice!(admin, %{invoice_identifier: number, seller_nip: "1234563218"})

        payment =
          uploaded_invoice_payment!(
            admin,
            bank_account,
            Map.merge(
              %{
                booking_date: ~D[2026-01-24],
                value_date: ~D[2026-01-24],
                remittance_information_unstructured: number
              },
              payment_attrs
            )
          )

        {invoice, payment}
      end

      link = fn {invoice, payment} ->
        assert InvoiceMatching.match_cost_invoice_to_transaction(invoice.id, payment.id, scope) ==
                 :ok

        linked_transaction_ids(invoice, scope)
      end

      other_number =
        upload.("FV 1/01/2026", %{remittance_information_unstructured: "FV 9/01/2026 100 PLN"})

      other_seller = upload.("FV 2/01/2026", %{creditor_account: "PL" <> other_account})
      {invoice, payment} = refused = upload.("FV 3/01/2026", %{})
      Core.snooze_inbox_item!(Refusals.inbox_id(invoice, payment), nil, scope: scope_for(admin))

      assert Enum.map([other_number, other_seller, refused], link) == [[], [], []]

      # Less than automatic matching needs is still enough, but not when another invoice took it all.
      {invoice, payment} =
        likely = upload.("FV 4/01/2026", %{remittance_information_unstructured: "Payment"})

      assert [{_transaction, score}] =
               InvoiceMatching.score_and_sort_transactions(
                 Invoicing.get_cost_invoice!(invoice.id, load: [:effective_amount], scope: scope),
                 Finances.list_transactions!(%{ids: [payment.id]}, load: [:amount], scope: scope)
               )

      assert score > 0.9 and score < 0.9989
      assert link.(likely) == [payment.id]

      {second_invoice, _payment} = upload.("FV 5/01/2026", %{})
      assert link.({second_invoice, payment}) == []
    end

    test "links an invoice uploaded for a payment months late when its title names the invoice" do
      admin = admin_fixture()
      scope = InvoiceMatching.matcher_scope(admin.member.organization_id)
      bank_account = bank_account_fixture!(admin)

      # Due on 2026-01-24.
      upload = fn number, title ->
        invoice = uploaded_cost_invoice!(admin, %{invoice_identifier: number})

        payment =
          uploaded_invoice_payment!(admin, bank_account, %{
            remittance_information_unstructured: title,
            booking_date: ~D[2026-06-10],
            value_date: ~D[2026-06-10]
          })

        {invoice, payment}
      end

      {_invoice, payment} = named = upload.("FV 1/01/2026", "FV 1/01/2026")
      unnamed = upload.("FV 2/01/2026", "Payment 100 PLN")
      {invoice, refused_payment} = refused = upload.("FV 3/01/2026", "FV 3/01/2026")

      Core.snooze_inbox_item!(Refusals.inbox_id(invoice, refused_payment), nil, scope: scope_for(admin))

      linked =
        for {invoice, payment} <- [named, unnamed, refused] do
          assert InvoiceMatching.match_cost_invoice_to_transaction(invoice.id, payment.id, scope) ==
                   :ok

          linked_transaction_ids(invoice, scope)
        end

      assert linked == [[payment.id], [], []]
    end

    test "reports a failure, which nothing may try again, and leaves the invoice saved" do
      admin = admin_fixture()
      scope = InvoiceMatching.matcher_scope(admin.member.organization_id)
      # There is no exchange rate for its currency.
      invoice = uploaded_cost_invoice!(admin, %{amount: Money.new!("KZT", "-100.00")})
      payment = uploaded_invoice_payment!(admin, bank_account_fixture!(admin), %{})
      receive_sentry_reports()

      result = InvoiceMatching.match_cost_invoice_to_transaction(invoice.id, payment.id, scope)

      assert_received {:sentry_report, %{tags: %{action: :uploaded_invoice_link, error_kind: kind}}}

      assert kind =~ "ExchangeRateError"
      assert result == :ok
      assert linked_transaction_ids(invoice, scope) == []
    end
  end

  # Runs in this process, so the test receives the reports as they would leave the application.
  defp receive_sentry_reports do
    test = self()

    SentrySDK.put_config(:before_send, fn event ->
      send(test, {:sentry_report, Firmowid.Sentry.before_send(event)})
      nil
    end)

    SentrySDK.put_config(:dsn, "http://public@localhost:1/1")

    on_exit(fn ->
      SentrySDK.put_config(:dsn, nil)
      SentrySDK.put_config(:before_send, {Firmowid.Sentry, :before_send})
    end)
  end

  test "an automatic link is made only while the pair is unsettled and nobody refused it" do
    admin = admin_fixture()
    scope = scope_for(admin)
    matcher = InvoiceMatching.matcher_scope(admin.member.organization_id)
    bank_account = bank_account_fixture!(admin)

    link = fn transaction, invoice, opts ->
      match = %{confidence_score: 0.9999, source: :auto_match}
      invoice = Ash.load!(invoice, :effective_amount, scope: matcher)
      InvoiceMatching.link_unsettled(transaction, [invoice], match, matcher, opts)
    end

    invoice = uploaded_cost_invoice!(admin)
    payment = uploaded_invoice_payment!(admin, bank_account, %{})
    skipped_invoice = uploaded_cost_invoice!(admin, %{skip_invoicing: true})
    skipped_payment = uploaded_invoice_payment!(admin, bank_account, %{skip_invoicing: true})

    assert link.(payment, skipped_invoice, []) == {:ok, :settled}
    assert link.(skipped_payment, invoice, []) == {:ok, :settled}

    # Refused after the pair was found.
    refused = uploaded_invoice_payment!(admin, bank_account, %{})
    Core.snooze_inbox_item!(Refusals.inbox_id(invoice, refused), nil, scope: scope)
    assert link.(refused, invoice, []) == {:ok, :settled}

    assert linked_transaction_ids(invoice, scope) == []
    assert linked_transaction_ids(skipped_invoice, scope) == []

    assert link.(payment, invoice, []) == {:ok, :linked}

    # An uploaded document may be the second one of a transfer, while the transfer has money left.
    second_invoice = uploaded_cost_invoice!(admin)
    assert link.(payment, second_invoice, []) == {:ok, :settled}
    assert link.(payment, second_invoice, transaction: :matchable) == {:ok, :settled}
    assert linked_transaction_ids(second_invoice, scope) == []

    larger =
      uploaded_invoice_payment!(admin, bank_account, %{amount: Money.new!("PLN", "-200.00")})

    assert link.(larger, uploaded_cost_invoice!(admin), []) == {:ok, :linked}
    assert link.(larger, second_invoice, []) == {:ok, :settled}
    assert link.(larger, second_invoice, transaction: :matchable) == {:ok, :linked}
    assert linked_transaction_ids(second_invoice, scope) == [larger.id]
  end

  test "an automatic link is not made once a correction changes what the cost asks for" do
    admin = admin_fixture()
    scope = scope_for(admin)
    matcher = InvoiceMatching.matcher_scope(admin.member.organization_id)

    invoice =
      admin
      |> uploaded_cost_invoice!(%{ksef_number: "KSEF-CORRECTED"})
      |> Ash.load!(:effective_amount, scope: matcher)

    payment = uploaded_invoice_payment!(admin, bank_account_fixture!(admin), %{})

    # From -100.00 to -500.00, after the pair was found.
    uploaded_cost_invoice!(admin, %{
      invoice_type: :kor,
      original_invoice_ksef_number: "KSEF-CORRECTED",
      amount: Money.new!("PLN", "-400.00")
    })

    match = %{confidence_score: 0.9999, source: :auto_match}
    assert InvoiceMatching.link_unsettled(payment, [invoice], match, matcher) == {:ok, :settled}
    assert linked_transaction_ids(invoice, scope) == []
  end

  test "an automatic link is not made once the invoice is paid through its correction" do
    admin = admin_fixture()
    scope = scope_for(admin)
    matcher = InvoiceMatching.matcher_scope(admin.member.organization_id)
    bank_account = bank_account_fixture!(admin)
    invoice = uploaded_cost_invoice!(admin, %{ksef_number: "KSEF-CORRECTED"})

    correction =
      uploaded_cost_invoice!(admin, %{
        invoice_type: :kor,
        original_invoice_ksef_number: "KSEF-CORRECTED",
        amount: Money.new!("PLN", "-10.00")
      })

    [paid, found] = for _transfer <- 1..2, do: uploaded_invoice_payment!(admin, bank_account, %{})

    # After the pair was found. The page links no transfer to a correction whose original is known.
    CostInvoiceTransaction.create!(%{cost_invoice_id: correction.id, transaction_id: paid.id},
      scope: scope
    )

    match = %{confidence_score: 0.9999, source: :auto_match}
    assert InvoiceMatching.link_unsettled(found, [invoice], match, matcher) == {:ok, :settled}
    assert linked_transaction_ids(invoice, scope) == []
  end

  test "a transfer is linked to an invoice only once" do
    admin = admin_fixture()
    scope = scope_for(admin)
    invoice = uploaded_cost_invoice!(admin)
    payment = uploaded_invoice_payment!(admin, bank_account_fixture!(admin), %{})
    link = %{cost_invoice_id: invoice.id, transaction_id: payment.id}

    assert {:ok, _link} = CostInvoiceTransaction.create(link, scope: scope)
    assert {:error, %Ash.Error.Invalid{}} = CostInvoiceTransaction.create(link, scope: scope)

    # Connecting it again on the page changes nothing.
    invoice = Invoicing.get_cost_invoice!(invoice.id, scope: scope)
    Invoicing.connect_cost_invoice_transactions!(invoice, [payment.id], scope: scope)
    assert linked_transaction_ids(invoice, scope) == [payment.id]
  end

  test "a transfer without an exchange rate does not stop the matching of the others" do
    admin = admin_fixture()
    scope = scope_for(admin)
    matcher = InvoiceMatching.matcher_scope(admin.member.organization_id)
    bank_account = bank_account_fixture!(admin)
    invoice = uploaded_cost_invoice!(admin)

    unconvertible =
      uploaded_invoice_payment!(admin, bank_account, %{amount: Money.new!("KZT", "-100.00")})

    payment = certain_payment!(admin, bank_account, invoice)

    assert InvoiceMatching.judge_pair(CostInvoice, invoice.id, unconvertible.id, matcher) ==
             {:uncertain, :failed}

    assert {:error, %InvoiceMatching.PassError{count: 1}} =
             InvoiceMatching.match_cost_invoices(matcher)

    assert linked_transaction_ids(invoice, scope) == [payment.id]
  end

  test "an invoice that cannot be judged keeps others from the transfers it might have fitted" do
    admin = admin_fixture()
    scope = scope_for(admin)
    matcher = InvoiceMatching.matcher_scope(admin.member.organization_id)
    invoice = uploaded_cost_invoice!(admin)
    # There is no exchange rate for its currency.
    uploaded_cost_invoice!(admin, %{amount: Money.new!("KZT", "-100.00")})
    payment = certain_payment!(admin, bank_account_fixture!(admin), invoice)

    assert {:error, %InvoiceMatching.PassError{count: 1}} =
             InvoiceMatching.match_cost_invoices(matcher)

    assert linked_transaction_ids(invoice, scope) == []

    assert InvoiceMatching.judge_pair(CostInvoice, invoice.id, payment.id, matcher) ==
             {:uncertain, :rival}
  end

  test "an invoice that cannot be judged does not stop the matching outside its dates" do
    admin = admin_fixture()
    scope = scope_for(admin)
    matcher = InvoiceMatching.matcher_scope(admin.member.organization_id)
    bank_account = bank_account_fixture!(admin)
    invoice = uploaded_cost_invoice!(admin)
    payment = certain_payment!(admin, bank_account, invoice)

    uploaded_cost_invoice!(admin, %{
      amount: Money.new!("KZT", "-100.00"),
      issue_date: ~D[2026-06-10],
      due_date: ~D[2026-06-24]
    })

    # Only a transfer within its dates makes it ask for the exchange rate.
    uploaded_invoice_payment!(admin, bank_account, %{booking_date: ~D[2026-06-20]})

    assert InvoiceMatching.judge_pair(CostInvoice, invoice.id, payment.id, matcher) == :certain

    assert {:error, %InvoiceMatching.PassError{count: 1}} =
             InvoiceMatching.match_cost_invoices(matcher)

    assert linked_transaction_ids(invoice, scope) == [payment.id]
  end

  test "a lost database connection stops a pass instead of failing each of its records" do
    attempt = fn fun -> InvoiceMatching.attempt([%CostInvoice{id: Ash.UUID.generate()}], fun) end

    lost = DBConnection.ConnectionError.exception("tcp recv: closed")
    assert_raise DBConnection.ConnectionError, fn -> attempt.(fn -> raise lost end) end
    assert_raise DBConnection.ConnectionError, fn -> attempt.(fn -> {:error, lost} end) end

    # Ash passes it on with only its text left.
    passed_on = Ash.Error.to_error_class(Ash.Error.to_ash_error(lost))
    assert_raise Ash.Error.Unknown, fn -> attempt.(fn -> {:error, passed_on} end) end
  end

  test "a payment months late is proposed when its title names the invoice, but not linked by itself" do
    admin = admin_fixture()
    scope = scope_for(admin)
    matcher = InvoiceMatching.matcher_scope(admin.member.organization_id)
    bank_account = bank_account_fixture!(admin)

    # Due on 2026-01-24.
    invoice =
      Ash.load!(uploaded_cost_invoice!(admin), [:effective_amount, :transactions], scope: scope)

    pay = fn title ->
      uploaded_invoice_payment!(admin, bank_account, %{
        remittance_information_unstructured: title,
        booking_date: ~D[2026-06-10],
        value_date: ~D[2026-06-10]
      })
    end

    pay.("Payment for invoice 100 PLN")
    assert InvoiceMatching.get_potential_transactions_for_invoice(invoice, scope) == []

    payment = pay.(invoice.invoice_identifier)

    assert [{%{id: listed}, _score}] =
             InvoiceMatching.get_potential_transactions_for_invoice(invoice, scope)

    assert listed == payment.id

    pending = InvoiceMatching.list_pending_transactions(scope)

    assert [{%{id: recommended_for}, %{id: recommended}, _score}] =
             InvoiceMatching.recommendations(
               pending,
               scope,
               RecommendationThresholds.high_threshold()
             )

    assert {recommended_for, recommended} == {invoice.id, payment.id}

    assert InvoiceMatching.match_cost_invoices(matcher) == :ok
    assert linked_transaction_ids(invoice, scope) == []

    assert InvoiceMatching.judge_pair(CostInvoice, invoice.id, payment.id, matcher) ==
             {:uncertain, :booked_late}

    # Nor is it a rival of a payment made in time.
    in_time =
      uploaded_invoice_payment!(admin, bank_account, %{
        remittance_information_unstructured: invoice.invoice_identifier,
        booking_date: ~D[2026-01-24],
        value_date: ~D[2026-01-24]
      })

    assert InvoiceMatching.match_cost_invoices(matcher) == :ok
    assert linked_transaction_ids(invoice, scope) == [in_time.id]
  end

  test "a part of an invoice is only listed on both pages, and is no rival of its payment" do
    admin = admin_fixture()
    scope = scope_for(admin)
    matcher = InvoiceMatching.matcher_scope(admin.member.organization_id)
    bank_account = bank_account_fixture!(admin)

    invoice =
      Ash.load!(uploaded_cost_invoice!(admin), [:effective_amount, :transactions], scope: scope)

    part =
      uploaded_invoice_payment!(admin, bank_account, %{
        amount: Money.new!("PLN", "-89.00"),
        booking_date: ~D[2026-01-24],
        value_date: ~D[2026-01-24],
        remittance_information_unstructured: invoice.invoice_identifier
      })

    assert InvoiceMatching.match_cost_invoices(matcher) == :ok
    assert linked_transaction_ids(invoice, scope) == []

    pending = InvoiceMatching.list_pending_transactions(scope)
    assert InvoiceMatching.recommendations(pending, scope, 0.0) == []

    assert [{%{id: listed_part}, score}] =
             InvoiceMatching.get_potential_transactions_for_invoice(invoice, scope)

    # Only its amount keeps automatic matching from it, not its score.
    assert RegressionPredictor.confident_match?(score)

    assert [{%{id: listed_invoice}, _score}] =
             InvoiceMatching.get_potential_invoices_for_transaction(part, scope)

    assert {listed_invoice, listed_part} == {invoice.id, part.id}

    payment =
      uploaded_invoice_payment!(admin, bank_account, %{
        booking_date: ~D[2026-01-24],
        value_date: ~D[2026-01-24],
        remittance_information_unstructured: invoice.invoice_identifier
      })

    assert InvoiceMatching.judge_pair(CostInvoice, invoice.id, payment.id, matcher) == :certain
    assert InvoiceMatching.match_cost_invoices(matcher) == :ok
    assert linked_transaction_ids(invoice, scope) == [payment.id]
  end

  test "automatic matching leaves alone what a person refused and what the title contradicts" do
    admin = admin_fixture()
    scope = scope_for(admin)
    matcher = InvoiceMatching.matcher_scope(admin.member.organization_id)
    bank_account = bank_account_fixture!(admin)
    invoice = uploaded_cost_invoice!(admin)

    pay = fn title ->
      uploaded_invoice_payment!(admin, bank_account, %{
        remittance_information_unstructured: title,
        booking_date: ~D[2026-01-24],
        value_date: ~D[2026-01-24]
      })
    end

    # Everything but the number agrees, which alone is enough for the model.
    pay.("FV CI/UPLOAD/0 100 PLN")
    assert InvoiceMatching.match_cost_invoices(matcher) == :ok
    assert linked_transaction_ids(invoice, scope) == []

    undone = pay.(invoice.invoice_identifier)
    assert InvoiceMatching.match_cost_invoices(matcher) == :ok
    assert linked_transaction_ids(invoice, scope) == [undone.id]

    Invoicing.disconnect_cost_invoice_transactions!(invoice, [undone.id], scope: scope)
    assert InvoiceMatching.match_cost_invoices(matcher) == :ok
    assert linked_transaction_ids(invoice, scope) == []

    refused = pay.(invoice.invoice_identifier)
    Core.snooze_inbox_item!(Refusals.inbox_id(invoice, refused), nil, scope: scope)
    refused_overdue = pay.(invoice.invoice_identifier)

    Core.snooze_inbox_item!(Refusals.overdue_inbox_id(invoice, refused_overdue), nil, scope: scope)

    assert InvoiceMatching.match_cost_invoices(matcher) == :ok
    assert linked_transaction_ids(invoice, scope) == []

    # None is proposed again, and another payment still is linked, also one put aside for some days.
    pending = InvoiceMatching.list_pending_transactions(scope)

    proposed =
      for {_, transaction, _} <- InvoiceMatching.recommendations(pending, scope, 0.0),
          do: transaction.id

    refute Enum.any?([undone, refused, refused_overdue], &(&1.id in proposed))

    payment = pay.(invoice.invoice_identifier)
    Core.snooze_inbox_item!(Refusals.inbox_id(invoice, payment), 7, scope: scope)
    assert InvoiceMatching.match_cost_invoices(matcher) == :ok
    assert linked_transaction_ids(invoice, scope) == [payment.id]
  end

  test "automatic matching leaves a likely pair below its threshold for a person" do
    admin = admin_fixture()
    scope = scope_for(admin)
    matcher = InvoiceMatching.matcher_scope(admin.member.organization_id)
    bank_account = bank_account_fixture!(admin)
    invoice = uploaded_cost_invoice!(admin)

    pay = fn title ->
      uploaded_invoice_payment!(admin, bank_account, %{
        remittance_information_unstructured: title,
        booking_date: ~D[2026-01-24],
        value_date: ~D[2026-01-24]
      })
    end

    # The seller, the amount and the day agree, but the title tells nothing.
    pay.("Payment for invoice")

    assert [{_transaction, score}] =
             InvoiceMatching.score_and_sort_transactions(
               Invoicing.get_cost_invoice!(invoice.id, load: [:effective_amount], scope: scope),
               InvoiceMatching.list_pending_transactions(scope, [:amount])
             )

    assert score > 0.95 and score < 0.9989
    assert InvoiceMatching.match_cost_invoices(matcher) == :ok
    assert linked_transaction_ids(invoice, scope) == []

    sure = pay.("Payment 100 PLN")
    assert InvoiceMatching.match_cost_invoices(matcher) == :ok
    assert linked_transaction_ids(invoice, scope) == [sure.id]
  end

  # The model compares amounts without their sign.
  test "an outgoing transfer is never the payment of an invoice the seller refunds" do
    admin = admin_fixture()
    scope = scope_for(admin)
    matcher = InvoiceMatching.matcher_scope(admin.member.organization_id)
    bank_account = bank_account_fixture!(admin)

    refund =
      uploaded_cost_invoice!(admin, %{
        invoice_type: :roz,
        amount: Money.new!("PLN", "100.00")
      })

    transfer =
      uploaded_invoice_payment!(admin, bank_account, %{
        remittance_information_unstructured: refund.invoice_identifier,
        booking_date: ~D[2026-01-24],
        value_date: ~D[2026-01-24]
      })

    assert InvoiceMatching.match_cost_invoices(matcher) == :ok
    assert linked_transaction_ids(refund, scope) == []

    assert InvoiceMatching.match_cost_invoice_to_transaction(refund.id, transfer.id, matcher) ==
             :ok

    assert linked_transaction_ids(refund, scope) == []

    refund = Invoicing.get_cost_invoice!(refund.id, load: [:effective_amount], scope: scope)
    assert InvoiceMatching.get_potential_transactions_for_invoice(refund, scope) == []
    assert InvoiceMatching.get_potential_invoices_for_transaction(transfer, scope) == []

    pending = InvoiceMatching.list_pending_transactions(scope)
    assert InvoiceMatching.recommendations(pending, scope, 0.0) == []
  end

  describe "refunds from a seller" do
    setup do
      admin = admin_fixture()
      bank_account = bank_account_fixture!(admin)

      %{
        admin: admin,
        scope: scope_for(admin),
        pay: &uploaded_invoice_payment!(admin, bank_account, &1),
        refund:
          &uploaded_invoice_payment!(
            admin,
            bank_account,
            Map.merge(
              %{
                debtor_name: "Supplier Sp. z o.o.",
                creditor_name: "Firmowid Sp. z o.o.",
                amount: Money.new!("PLN", "200.00"),
                booking_date: ~D[2026-02-12],
                value_date: ~D[2026-02-12],
                remittance_information_unstructured: "Zwrot"
              },
              &1
            )
          )
      }
    end

    for {kind, paid?} <- [{"an unpaid correction", false}, {"a paid original", true}] do
      test "are proposed on both sides for #{kind}", context do
        %{admin: admin, scope: scope, pay: pay, refund: refund} = context

        invoice =
          if unquote(paid?),
            do: corrected_invoice!(admin),
            else: refund_correction!(admin, "KSEF-ELSEWHERE")

        if unquote(paid?) do
          payment =
            pay.(%{
              amount: Money.new!("PLN", "-1000.00"),
              booking_date: ~D[2026-01-20],
              value_date: ~D[2026-01-20]
            })

          Invoicing.connect_cost_invoice_transactions!(invoice, [payment.id], scope: scope)
        end

        linked = linked_transaction_ids(invoice, scope)
        transfer = refund.(%{})

        others = [
          refund.(%{
            amount: Money.new!("PLN", "-200.00"),
            creditor_name: "Supplier Sp. z o.o.",
            debtor_name: "Firmowid Sp. z o.o."
          }),
          refund.(%{debtor_name: "Unrelated Bakery"})
        ]

        assert pending_proposals(invoice, scope) == [transfer.id]

        assert [{proposed, _score}] =
                 InvoiceMatching.get_potential_invoices_for_transaction(transfer, scope)

        assert proposed.id == invoice.id
        assert Money.equal?(proposed.effective_amount, Money.new!("PLN", "200.00"))

        for other <- others,
            do: assert(InvoiceMatching.get_potential_invoices_for_transaction(other, scope) == [])

        assert recommended_ids(scope) == [{invoice.id, transfer.id}]

        # A person skipped the invoice so that nothing is looked for.
        skipped = Ash.Seed.update!(invoice, %{skip_invoicing: true})
        assert pending_proposals(invoice, scope) == []
        assert InvoiceMatching.get_potential_invoices_for_transaction(transfer, scope) == []
        assert recommended_ids(scope) == []
        Ash.Seed.update!(skipped, %{skip_invoicing: false})

        Core.snooze_inbox_item!(Refusals.inbox_id(invoice, transfer), nil, scope: scope)
        assert recommended_ids(scope) == []

        # Nothing links by itself, whatever the title says.
        refund.(%{remittance_information_unstructured: "KOR 3/2026 200 PLN"})
        matcher = InvoiceMatching.matcher_scope(admin.member.organization_id)
        assert InvoiceMatching.match_cost_invoices(matcher) == :ok
        assert InvoiceMatching.match_sales_invoices(matcher) == :ok
        assert linked_transaction_ids(invoice, scope) == linked
      end
    end

    test "are never looked for among the payments of a cost to pay", %{
      admin: admin,
      scope: scope,
      refund: refund
    } do
      pending = uploaded_cost_invoice!(admin, %{amount: Money.new!("PLN", "-200.00")})
      corrected = corrected_invoice!(admin)

      for title <- [pending.invoice_identifier, "KOR 3/2026"] do
        transfer =
          refund.(%{
            remittance_information_unstructured: title,
            booking_date: ~D[2026-01-24],
            value_date: ~D[2026-01-24]
          })

        assert InvoiceMatching.get_potential_invoices_for_transaction(transfer, scope) == []
      end

      assert pending_proposals(pending, scope) == []
      assert pending_proposals(corrected, scope) == []

      assert scope
             |> InvoiceMatching.list_pending_transactions()
             |> InvoiceMatching.recommendations(scope, 0.0) == []
    end

    test "leave no outgoing transfer to propose for an invoice paid before its correction", %{
      admin: admin,
      scope: scope,
      pay: pay,
      refund: refund
    } do
      invoice = corrected_invoice!(admin)
      payment = pay.(%{amount: Money.new!("PLN", "-1000.00")})
      Invoicing.connect_cost_invoice_transactions!(invoice, [payment.id], scope: scope)

      pay.(%{amount: Money.new!("PLN", "-800.00")})
      assert pending_proposals(invoice, scope) == []

      transfer = refund.(%{})
      assert pending_proposals(invoice, scope) == [transfer.id]
    end

    test "are looked for on an invoice paid in another currency only when it was paid first", %{
      admin: admin,
      scope: scope,
      pay: pay,
      refund: refund
    } do
      invoice = corrected_invoice!(admin, "EUR")
      payment = pay.(%{amount: Money.new!("PLN", "-4300.00"), booking_date: ~D[2026-01-20]})
      Invoicing.connect_cost_invoice_transactions!(invoice, [payment.id], scope: scope)

      transfer = refund.(%{amount: Money.new!("EUR", "200.00")})
      assert pending_proposals(invoice, scope) == [transfer.id]

      # The day after the correction.
      Ash.Seed.update!(payment, %{booking_date: ~D[2026-02-11]})
      assert pending_proposals(invoice, scope) == []
      assert InvoiceMatching.get_potential_invoices_for_transaction(transfer, scope) == []
    end

    test "leave a transfer that also fits a sale to the one its title names", %{
      admin: admin,
      scope: scope,
      refund: refund
    } do
      correction = refund_correction!(admin, "KSEF-ELSEWHERE")

      sale =
        seed_sales_disconnect_invoice!(admin.member.organization_id, %{
          buyer_full_name: "Supplier Sp. z o.o.",
          issue_date: ~D[2026-02-10],
          due_date: ~D[2026-02-24],
          invoice_number: "SI 7/2026",
          ksef_number: "KSEF-SALE",
          sales_invoice_items: [
            %{
              index: 0,
              name: "Usługa",
              quantity: Decimal.new(1),
              unit: "szt.",
              unit_price: Decimal.new("200.00"),
              vat_rate: "zw",
              organization_id: admin.member.organization_id
            }
          ]
        })

      for {title, wanted} <- [{"KOR 3/2026", correction}, {"SI 7/2026", sale}] do
        transfer = refund.(%{remittance_information_unstructured: title})
        assert recommended_ids(scope) == [{wanted.id, transfer.id}]

        listed =
          for {invoice, _score} <-
                InvoiceMatching.get_potential_invoices_for_transaction(transfer, scope),
              do: invoice.id

        assert hd(listed) == wanted.id
        assert Enum.sort(listed) == Enum.sort([correction.id, sale.id])
        Ash.Seed.update!(transfer, %{skip_invoicing: true})
      end
    end

    # Lowers the invoice from 1000 to 800.
    defp corrected_invoice!(admin, currency \\ "PLN") do
      invoice =
        uploaded_cost_invoice!(admin, %{
          invoice_type: :vat,
          ksef_number: "KSEF-CORRECTED",
          amount: Money.new!(currency, "-1000.00")
        })

      refund_correction!(admin, "KSEF-CORRECTED", currency)
      invoice
    end

    defp refund_correction!(admin, original_ksef_number, currency \\ "PLN") do
      uploaded_cost_invoice!(admin, %{
        invoice_type: :kor,
        invoice_identifier: "KOR 3/2026",
        original_invoice_ksef_number: original_ksef_number,
        amount: Money.new!(currency, "200.00"),
        issue_date: ~D[2026-02-10],
        due_date: nil
      })
    end

    defp pending_proposals(invoice, scope) do
      linked = linked_transaction_ids(invoice, scope)

      invoice =
        Invoicing.get_cost_invoice!(invoice.id,
          load: [:effective_amount, :transactions],
          scope: scope
        )

      for {%{id: id}, _score} <-
            InvoiceMatching.get_potential_transactions_for_invoice(invoice, scope),
          id not in linked,
          do: id
    end

    defp recommended_ids(scope) do
      pairs =
        scope
        |> InvoiceMatching.list_pending_transactions()
        |> InvoiceMatching.recommendations(scope, RecommendationThresholds.high_threshold())

      for {invoice, transaction, _score} <- pairs, do: {invoice.id, transaction.id}
    end
  end

  test "an incoming transfer is never the payment of a sales invoice that owes the buyer money" do
    admin = admin_fixture()
    scope = scope_for(admin)
    organization_id = admin.member.organization_id
    item = %{index: 0, name: "Usługa", quantity: Decimal.new(1), unit: "szt."}
    price = %{unit_price: Decimal.new("100.00"), vat_rate: "23", organization_id: organization_id}

    # 123.00 less the 223.00 deducted: 100.00 to give back.
    invoice =
      seed_sales_disconnect_invoice!(organization_id, %{
        issue_date: ~D[2026-01-10],
        due_date: ~D[2026-01-24],
        sales_invoice_items: [Map.merge(item, price)],
        settlement_entries: [
          %{
            index: 0,
            kind: :deduction,
            amount: Decimal.new("223.00"),
            reason: "Zwrot",
            organization_id: organization_id
          }
        ]
      })

    transfer =
      uploaded_invoice_payment!(admin, bank_account_fixture!(admin), %{
        debtor_name: invoice.buyer_full_name,
        amount: Money.new!("PLN", "100.00"),
        remittance_information_unstructured: invoice.invoice_number
      })

    assert InvoiceMatching.match_sales_invoices(InvoiceMatching.matcher_scope(organization_id)) ==
             :ok

    invoice =
      Invoicing.get_sales_invoice!(invoice.id,
        load: [:transactions, :effective_amount_due, :effective_buyer_display_name_label],
        scope: scope
      )

    assert Money.equal?(invoice.effective_amount_due, Money.new!("PLN", "-100.00"))
    assert invoice.transactions == []
    assert InvoiceMatching.get_potential_transactions_for_invoice(invoice, scope) == []
    assert InvoiceMatching.get_potential_invoices_for_transaction(transfer, scope) == []

    pending = InvoiceMatching.list_pending_transactions(scope)
    assert InvoiceMatching.recommendations(pending, scope, 0.0) == []
  end

  test "automatic matching leaves a transfer to another supplier's account for a person" do
    admin = admin_fixture()
    scope = scope_for(admin)
    matcher = InvoiceMatching.matcher_scope(admin.member.organization_id)
    bank_account = bank_account_fixture!(admin)
    jan = "1234563218"
    ewa = "5260250274"

    # Both suppliers number from 1 every month and send the same amount. Each case gives the
    # transfer's account on such an earlier invoice, or on none.
    cases = [
      another: %{seller_nip: ewa},
      same: %{seller_nip: "PL" <> jan},
      factor: %{seller_nip: ewa, account_is_factors: true},
      unknown: nil
    ]

    [another | others] =
      for {{_case, earlier}, index} <- Enum.with_index(cases, 1) do
        account = "6110901014000007121981287#{index}"
        amount = Money.new!("PLN", -1000 * index)
        number = "0#{index}/01/2026"

        if earlier do
          uploaded_cost_invoice!(
            admin,
            Map.merge(earlier, %{account_number: account, skip_invoicing: true})
          )
        end

        invoice =
          uploaded_cost_invoice!(admin, %{
            seller: "Acme Studio Jan",
            seller_display_name: "Acme Studio Jan",
            seller_nip: jan,
            account_number: "50102013300000210201234567",
            invoice_identifier: number,
            amount: amount
          })

        payment =
          uploaded_invoice_payment!(admin, bank_account, %{
            creditor_name: "Acme Studio Ewa",
            creditor_account: "PL" <> account,
            amount: amount,
            booking_date: ~D[2026-01-24],
            value_date: ~D[2026-01-24],
            remittance_information_unstructured: number
          })

        {invoice, payment}
      end

    assert InvoiceMatching.match_cost_invoices(matcher) == :ok

    for {invoice, payment} <- others,
        do: assert(linked_transaction_ids(invoice, scope) == [payment.id])

    {invoice, payment} = another
    assert linked_transaction_ids(invoice, scope) == []

    pending = InvoiceMatching.list_pending_transactions(scope)
    assert [{proposed, transaction, _}] = InvoiceMatching.recommendations(pending, scope, 0.9989)
    assert {proposed.id, transaction.id} == {invoice.id, payment.id}
  end

  test "a cost paid through its correction takes no second payment by itself" do
    admin = admin_fixture()
    scope = scope_for(admin)
    matcher = InvoiceMatching.matcher_scope(admin.member.organization_id)
    bank_account = bank_account_fixture!(admin)

    # Linked before the invoice it corrects reached Firmowid: later the link is refused.
    correction =
      uploaded_cost_invoice!(admin, %{
        invoice_type: :kor,
        original_invoice_ksef_number: "KSEF-CORRECTED",
        amount: Money.new!("PLN", "-10.00")
      })

    paid = uploaded_invoice_payment!(admin, bank_account, %{})
    Invoicing.connect_cost_invoice_transactions!(correction, [paid.id], scope: scope)

    invoice =
      uploaded_cost_invoice!(admin, %{
        ksef_number: "KSEF-CORRECTED",
        amount: Money.new!("PLN", "-90.00")
      })

    second =
      uploaded_invoice_payment!(admin, bank_account, %{
        remittance_information_unstructured: invoice.invoice_identifier
      })

    assert InvoiceMatching.match_cost_invoices(matcher) == :ok
    assert linked_transaction_ids(invoice, scope) == []

    assert InvoiceMatching.match_cost_invoice_to_transaction(invoice.id, second.id, matcher) ==
             :ok

    assert linked_transaction_ids(invoice, scope) == []

    invoice =
      Invoicing.get_cost_invoice!(invoice.id,
        load: [:effective_amount, :transactions],
        scope: scope
      )

    assert [{proposed, _score}] =
             InvoiceMatching.get_potential_transactions_for_invoice(invoice, scope)

    assert proposed.id == second.id
  end

  test "a sales invoice paid through its correction takes no second payment by itself" do
    admin = admin_fixture()
    scope = scope_for(admin)
    organization_id = admin.member.organization_id
    bank_account = bank_account_fixture!(admin)

    sale = fn attrs ->
      seed_sales_disconnect_invoice!(
        organization_id,
        Map.merge(
          %{
            issue_date: ~D[2026-01-10],
            due_date: ~D[2026-01-24],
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
          },
          attrs
        )
      )
    end

    invoice = sale.(%{ksef_number: "KSEF-CORRECTED"})

    correction =
      sale.(%{
        ksef_number: "KSEF-CORRECTION",
        ksef_invoice_kind: :kor,
        corrected_invoice_id: invoice.id
      })

    [paid, second] =
      for _payment <- 1..2 do
        uploaded_invoice_payment!(admin, bank_account, %{
          debtor_name: invoice.buyer_full_name,
          amount: Money.new!("PLN", "123.00"),
          remittance_information_unstructured: invoice.invoice_number
        })
      end

    # Linked before a correction was refused: now only the invoice it corrects takes a payment.
    Ash.Seed.seed!(SalesInvoiceTransaction, %{
      organization_id: organization_id,
      sales_invoice_id: correction.id,
      transaction_id: paid.id
    })

    assert InvoiceMatching.match_sales_invoices(InvoiceMatching.matcher_scope(organization_id)) ==
             :ok

    invoice =
      Invoicing.get_sales_invoice!(invoice.id,
        load: [
          :transactions,
          :effective_amount_due,
          :outstanding_amount,
          :effective_buyer_display_name_label
        ],
        scope: scope
      )

    assert invoice.transactions == []

    assert [{proposed, _score}] =
             InvoiceMatching.get_potential_transactions_for_invoice(invoice, scope)

    assert proposed.id == second.id
  end

  test "automatic matching leaves equally certain pairs for a person" do
    admin = admin_fixture()
    scope = scope_for(admin)
    bank_account = bank_account_fixture!(admin)

    invoice = &uploaded_cost_invoice!(admin, %{amount: Money.new!("PLN", &1)})

    pay = fn amount, title ->
      uploaded_invoice_payment!(admin, bank_account, %{
        amount: Money.new!("PLN", amount),
        remittance_information_unstructured: title,
        booking_date: ~D[2026-01-24],
        value_date: ~D[2026-01-24]
      })
    end

    # Two equal invoices and one payment, then one invoice and two equal payments.
    invoices = [invoice.("-100.00"), invoice.("-100.00"), invoice.("-200.00")]
    payment = pay.("-100.00", "Payment 100 PLN")
    for _twice <- 1..2, do: pay.("-200.00", "Payment 200 PLN")

    assert InvoiceMatching.match_cost_invoices(InvoiceMatching.matcher_scope(scope.tenant)) == :ok
    assert Enum.map(invoices, &linked_transaction_ids(&1, scope)) == [[], [], []]

    pending = InvoiceMatching.list_pending_transactions(scope)
    recommended = InvoiceMatching.recommendations(pending, scope, 0.9989)

    assert Enum.any?(recommended, fn {_invoice, transaction, _score} ->
             transaction.id == payment.id
           end)
  end

  test "the judgement of a pair names a rival on either side" do
    admin = admin_fixture()
    scope = InvoiceMatching.matcher_scope(admin.member.organization_id)
    bank_account = bank_account_fixture!(admin)

    pay = fn ->
      uploaded_invoice_payment!(admin, bank_account, %{
        remittance_information_unstructured: "Payment 100 PLN",
        booking_date: ~D[2026-01-24],
        value_date: ~D[2026-01-24]
      })
    end

    invoice = uploaded_cost_invoice!(admin)
    payment = pay.()
    judge = fn -> InvoiceMatching.judge_pair(CostInvoice, invoice.id, payment.id, scope) end
    assert judge.() == :certain

    equal_payment = pay.()
    assert judge.() == {:uncertain, :rival}

    Core.snooze_inbox_item!(Refusals.inbox_id(invoice, equal_payment), nil, scope: scope_for(admin))

    assert judge.() == :certain

    uploaded_cost_invoice!(admin)
    assert judge.() == {:uncertain, :rival}
  end

  test "automatic matching links equal pairs that a number or a person's refusal tells apart" do
    admin = admin_fixture()
    scope = scope_for(admin)
    bank_account = bank_account_fixture!(admin)

    invoice = fn number, amount ->
      uploaded_cost_invoice!(admin, %{
        invoice_identifier: number,
        amount: Money.new!("PLN", amount)
      })
    end

    pay = fn amount, title ->
      uploaded_invoice_payment!(admin, bank_account, %{
        amount: Money.new!("PLN", amount),
        remittance_information_unstructured: title,
        booking_date: ~D[2026-01-24],
        value_date: ~D[2026-01-24]
      })
    end

    first = invoice.("FV 1/01/2026", "-100.00")
    second = invoice.("FV 2/01/2026", "-100.00")
    second_payment = pay.("-100.00", "FV 2/01/2026")
    first_payment = pay.("-100.00", "FV 1/01/2026")

    third = invoice.("FV 3/01/2026", "-200.00")
    [third_payment, refused] = for _twice <- 1..2, do: pay.("-200.00", "Payment 200 PLN")
    Core.snooze_inbox_item!(Refusals.inbox_id(third, refused), nil, scope: scope)

    assert InvoiceMatching.match_cost_invoices(InvoiceMatching.matcher_scope(scope.tenant)) == :ok

    assert Enum.map([first, second, third], &linked_transaction_ids(&1, scope)) ==
             [[first_payment.id], [second_payment.id], [third_payment.id]]
  end

  test "suggests transfers from 30 days before the issue date, 60 of the exact amount, to 60 days after the due date" do
    admin = admin_fixture()
    scope = scope_for(admin)
    bank_account = bank_account_fixture!(admin)

    # Issued on 2026-01-10 and due on 2026-01-24.
    invoice =
      Ash.load!(uploaded_cost_invoice!(admin), [:effective_amount, :transactions], scope: scope)

    pay = fn amount, dates ->
      for date <- dates do
        uploaded_invoice_payment!(admin, bank_account, %{
          amount: Money.new!("PLN", amount),
          booking_date: date,
          value_date: date
        }).id
      end
    end

    [_too_early, first, last, _too_late] =
      pay.("-99.00", [~D[2025-12-10], ~D[2025-12-11], ~D[2026-03-25], ~D[2026-03-26]])

    [_too_early, exact] = pay.("-100.00", [~D[2025-11-10], ~D[2025-11-11]])

    suggested_ids = fn invoice ->
      invoice
      |> InvoiceMatching.get_potential_transactions_for_invoice(scope)
      |> Enum.map(fn {transaction, _score} -> transaction.id end)
      |> Enum.sort()
    end

    assert suggested_ids.(invoice) == Enum.sort([exact, first, last])
    assert suggested_ids.(%{invoice | due_date: nil}) == []
  end

  test "equally good candidates keep one order, the oldest first" do
    admin = admin_fixture()
    scope = scope_for(admin)
    bank_account = bank_account_fixture!(admin)
    [older, newer] = ids = Enum.sort([Ash.UUIDv7.generate(), Ash.UUIDv7.generate()])

    # The newer first, so that the order of insertion is the wrong one.
    [_newer, transfer] =
      for id <- [newer, older] do
        uploaded_cost_invoice!(admin, %{id: id})
        seed_sales_disconnect_invoice!(admin.member.organization_id, %{id: id})
        uploaded_invoice_payment!(admin, bank_account, %{id: id})
      end

    pending = InvoiceMatching.list_pending_transactions(scope)
    assert Enum.map(pending, & &1.id) == ids

    # Each invoice is proposed a transfer of its own.
    recommendations = InvoiceMatching.recommendations(pending, scope, 0.5)

    assert Enum.map(recommendations, fn {invoice, transaction, _score} ->
             {invoice.id, transaction.id}
           end) == [{older, older}, {newer, newer}]

    assert Enum.map(Invoicing.list_cost_invoices!(%{}, scope: scope), & &1.id) == ids
    assert Enum.map(Invoicing.list_sales_invoices!(%{}, scope: scope), & &1.id) == ids

    assert [{%{id: ^older}, score}, {%{id: ^newer}, score}] =
             InvoiceMatching.get_potential_invoices_for_transaction(transfer, scope)

    cost_invoice = Invoicing.get_cost_invoice!(older, load: [:effective_amount], scope: scope)
    newest_first = scope |> InvoiceMatching.list_pending_transactions([:amount]) |> Enum.reverse()

    assert [{%{id: ^older}, same}, {%{id: ^newer}, same}] =
             InvoiceMatching.score_and_sort_transactions(cost_invoice, newest_first)
  end

  test "a proposal that names the invoice is not given up for one that does not" do
    admin = admin_fixture()
    scope = scope_for(admin)
    bank_account = bank_account_fixture!(admin)

    [named, other] =
      for number <- ["FV 12/2026", "FV 13/2026"],
          do: uploaded_cost_invoice!(admin, %{invoice_identifier: number})

    [naming, silent] =
      for title <- ["FV 12/2026", "Payment for invoice"] do
        uploaded_invoice_payment!(admin, bank_account, %{
          remittance_information_unstructured: title
        })
      end

    # Only the transfer that names FV 12/2026 is left for FV 13/2026.
    Core.snooze_inbox_item!(Refusals.inbox_id(other, silent), nil, scope: scope)

    recommendations =
      scope
      |> InvoiceMatching.list_pending_transactions()
      |> InvoiceMatching.recommendations(scope, RecommendationThresholds.high_threshold())

    assert [{invoice, transaction, _score}] = recommendations
    assert {invoice.id, transaction.id} == {named.id, naming.id}
  end

  defp uploaded_cost_invoice!(admin, attrs \\ %{}) do
    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(
        %{
          seller: "Supplier Sp. z o.o.",
          seller_display_name: "Supplier Sp. z o.o.",
          invoice_identifier: "CI/UPLOAD/#{System.unique_integer([:positive])}",
          sale_date: ~D[2026-01-10],
          issue_date: ~D[2026-01-10],
          due_date: ~D[2026-01-24],
          amount: Money.new!("PLN", Decimal.new("-100.00")),
          skip_invoicing: false,
          organization_id: admin.member.organization_id
        },
        attrs
      )
    )
  end

  defp uploaded_invoice_payment!(admin, bank_account, attrs) do
    unique = System.unique_integer([:positive])

    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          transaction_id: "TX-UPLOAD-#{unique}",
          internal_transaction_id: "INT-TX-UPLOAD-#{unique}",
          creditor_name: "Supplier Sp. z o.o.",
          creditor_account: "PL02114020040000300201355387",
          debtor_name: "Firmowid Sp. z o.o.",
          debtor_account: "PL61109010140000071219812874",
          amount: Money.new!("PLN", Decimal.new("-100.00")),
          booking_date: ~D[2026-01-12],
          value_date: ~D[2026-01-12],
          remittance_information_unstructured: "Payment for invoice",
          bank_account_id: bank_account.id,
          skip_invoicing: false,
          organization_id: admin.member.organization_id
        },
        attrs
      )
    )
  end

  # One that names the invoice and comes on its due date.
  defp certain_payment!(admin, bank_account, invoice) do
    uploaded_invoice_payment!(admin, bank_account, %{
      remittance_information_unstructured: invoice.invoice_identifier,
      booking_date: invoice.due_date,
      value_date: invoice.due_date
    })
  end

  defp linked_transaction_ids(invoice, scope) do
    invoice.id
    |> Invoicing.get_cost_invoice!(load: [:transactions], scope: scope)
    |> Map.fetch!(:transactions)
    |> Enum.map(& &1.id)
  end

  describe "manual transaction disconnect" do
    test "a cost invoice given the same transaction twice is linked to it once" do
      admin = admin_fixture()
      scope = scope_for(admin)
      invoice = uploaded_cost_invoice!(admin)
      %{id: id} = uploaded_invoice_payment!(admin, bank_account_fixture!(admin), %{})

      assert {:ok, invoice} =
               Invoicing.connect_cost_invoice_transactions(invoice, [id, id], scope: scope)

      assert [%{transaction_id: ^id}] = CostInvoiceTransaction.read!(scope: scope)

      assert {:ok, _invoice} =
               Invoicing.disconnect_cost_invoice_transactions(invoice, [id, id], scope: scope)

      assert CostInvoiceTransaction.read!(scope: scope) == []
    end

    test "connect_sales_invoice_transactions/3 rejects an empty transaction list" do
      user = admin_fixture()
      scope = scope_for(user)
      organization_id = user.member.organization_id

      sales_invoice = seed_sales_disconnect_invoice!(organization_id)

      assert {:error, error} =
               Invoicing.connect_sales_invoice_transactions(
                 sales_invoice,
                 [],
                 scope: scope
               )

      assert Exception.message(error) =~ "Select at least one transaction."

      disconnected_invoice =
        Invoicing.get_sales_invoice!(sales_invoice.id, load: [:transactions], scope: scope)

      assert disconnected_invoice.transactions == []
    end

    test "disconnect_sales_invoice_transactions/3 rejects an empty transaction list" do
      user = admin_fixture()
      scope = scope_for(user)
      organization_id = user.member.organization_id

      sales_invoice = seed_sales_disconnect_invoice!(organization_id)
      transaction = seed_sales_disconnect_transaction!(organization_id)

      {:ok, _invoice} =
        Invoicing.connect_sales_invoice_transactions(sales_invoice, [transaction.id], scope: scope)

      connected_invoice =
        Invoicing.get_sales_invoice!(sales_invoice.id, load: [:transactions], scope: scope)

      assert Enum.map(connected_invoice.transactions, & &1.id) == [transaction.id]

      assert {:error, error} =
               Invoicing.disconnect_sales_invoice_transactions(
                 connected_invoice,
                 [],
                 scope: scope
               )

      assert Exception.message(error) =~ "Select at least one transaction."

      still_connected_invoice =
        Invoicing.get_sales_invoice!(sales_invoice.id, load: [:transactions], scope: scope)

      assert Enum.map(still_connected_invoice.transactions, & &1.id) == [transaction.id]
    end

    test "disconnect_all_sales_invoice_transactions/2 removes all linked transactions" do
      user = admin_fixture()
      scope = scope_for(user)
      organization_id = user.member.organization_id

      sales_invoice = seed_sales_disconnect_invoice!(organization_id)
      transaction = seed_sales_disconnect_transaction!(organization_id)

      {:ok, _invoice} =
        Invoicing.connect_sales_invoice_transactions(sales_invoice, [transaction.id], scope: scope)

      connected_invoice =
        Invoicing.get_sales_invoice!(sales_invoice.id, load: [:transactions], scope: scope)

      assert Enum.map(connected_invoice.transactions, & &1.id) == [transaction.id]

      assert {:ok, _invoice} =
               Invoicing.disconnect_all_sales_invoice_transactions(connected_invoice,
                 scope: scope
               )

      disconnected_invoice =
        Invoicing.get_sales_invoice!(sales_invoice.id, load: [:transactions], scope: scope)

      assert disconnected_invoice.transactions == []
    end

    test "disconnect_cost_invoice_transactions/3 rejects an empty transaction list" do
      user = admin_fixture()
      scope = scope_for(user)
      organization_id = user.member.organization_id

      cost_invoice = seed_cost_disconnect_invoice!(organization_id)
      transaction = seed_cost_disconnect_transaction!(organization_id)

      {:ok, _invoice} =
        Invoicing.connect_cost_invoice_transactions(cost_invoice, [transaction.id], scope: scope)

      connected_invoice =
        Invoicing.get_cost_invoice!(cost_invoice.id, load: [:transactions], scope: scope)

      assert Enum.map(connected_invoice.transactions, & &1.id) == [transaction.id]

      assert {:error, error} =
               Invoicing.disconnect_cost_invoice_transactions(
                 connected_invoice,
                 [],
                 scope: scope
               )

      assert Exception.message(error) =~ "Select at least one transaction."

      still_connected_invoice =
        Invoicing.get_cost_invoice!(cost_invoice.id, load: [:transactions], scope: scope)

      assert Enum.map(still_connected_invoice.transactions, & &1.id) == [transaction.id]
    end

    test "disconnect_all_cost_invoice_transactions/2 removes all linked transactions" do
      user = admin_fixture()
      scope = scope_for(user)
      organization_id = user.member.organization_id

      cost_invoice = seed_cost_disconnect_invoice!(organization_id)
      transaction = seed_cost_disconnect_transaction!(organization_id)

      {:ok, _invoice} =
        Invoicing.connect_cost_invoice_transactions(cost_invoice, [transaction.id], scope: scope)

      connected_invoice =
        Invoicing.get_cost_invoice!(cost_invoice.id, load: [:transactions], scope: scope)

      assert Enum.map(connected_invoice.transactions, & &1.id) == [transaction.id]

      assert {:ok, _invoice} =
               Invoicing.disconnect_all_cost_invoice_transactions(connected_invoice, scope: scope)

      disconnected_invoice =
        Invoicing.get_cost_invoice!(cost_invoice.id, load: [:transactions], scope: scope)

      assert disconnected_invoice.transactions == []
    end

    test "connect_cost_invoice_transactions/3 rejects an empty transaction list" do
      user = admin_fixture()
      scope = scope_for(user)
      organization_id = user.member.organization_id

      cost_invoice = seed_cost_disconnect_invoice!(organization_id)

      assert {:error, error} =
               Invoicing.connect_cost_invoice_transactions(
                 cost_invoice,
                 [],
                 scope: scope
               )

      assert Exception.message(error) =~ "Select at least one transaction."

      disconnected_invoice =
        Invoicing.get_cost_invoice!(cost_invoice.id, load: [:transactions], scope: scope)

      assert disconnected_invoice.transactions == []
    end

    test "connect_sales_invoice_transactions/3 allows transactions with a different currency" do
      user = admin_fixture()
      scope = scope_for(user)
      organization_id = user.member.organization_id

      sales_invoice = seed_sales_disconnect_invoice!(organization_id)

      transaction =
        seed_sales_disconnect_transaction!(organization_id, %{
          amount: Money.new!("EUR", Decimal.new("100.00"))
        })

      assert {:ok, _invoice} =
               Invoicing.connect_sales_invoice_transactions(sales_invoice, [transaction.id], scope: scope)

      connected_invoice =
        Invoicing.get_sales_invoice!(sales_invoice.id, load: [:transactions], scope: scope)

      assert Enum.map(connected_invoice.transactions, & &1.id) == [transaction.id]
    end

    test "connect_cost_invoice_transactions/3 allows transactions with a different currency" do
      user = admin_fixture()
      scope = scope_for(user)
      organization_id = user.member.organization_id

      cost_invoice = seed_cost_disconnect_invoice!(organization_id)

      transaction =
        seed_cost_disconnect_transaction!(organization_id, %{
          amount: Money.new!("EUR", Decimal.new("50.00"))
        })

      assert {:ok, _invoice} =
               Invoicing.connect_cost_invoice_transactions(cost_invoice, [transaction.id], scope: scope)

      connected_invoice =
        Invoicing.get_cost_invoice!(cost_invoice.id, load: [:transactions], scope: scope)

      assert Enum.map(connected_invoice.transactions, & &1.id) == [transaction.id]
    end

    test "connect_sales_invoice_transactions/3 rejects missing transactions" do
      user = admin_fixture()
      scope = scope_for(user)
      organization_id = user.member.organization_id

      sales_invoice = seed_sales_disconnect_invoice!(organization_id)

      assert {:error, error} =
               Invoicing.connect_sales_invoice_transactions(sales_invoice, [Ash.UUID.generate()], scope: scope)

      assert Exception.message(error) =~ "transaction_ids"

      disconnected_invoice =
        Invoicing.get_sales_invoice!(sales_invoice.id, load: [:transactions], scope: scope)

      assert disconnected_invoice.transactions == []
    end
  end

  describe "documents that can take no payment" do
    setup do
      admin = admin_fixture()
      scope = scope_for(admin)

      %{
        scope: scope,
        transfer: seed_sales_disconnect_transaction!(scope.tenant),
        sale: seed_sales_disconnect_invoice!(scope.tenant, %{ksef_number: "KSEF-SALE"})
      }
    end

    test "a sales correction and a sale whose payment is expected are refused, each with its reason",
         %{scope: scope, transfer: transfer, sale: sale} do
      correction = cancel_sale!(sale)
      paid_on_issue = seed_sales_disconnect_invoice!(scope.tenant, %{paid_on: ~D[2024-06-10]})

      expected =
        Ash.Seed.seed!(ExpectedTransaction, %{
          organization_id: scope.tenant,
          date: ~D[2024-06-10],
          amount: transfer.amount,
          description: "FV 12/2024"
        })

      Ash.Seed.seed!(SalesInvoiceExpectedTransaction, %{
        organization_id: scope.tenant,
        sales_invoice_id: paid_on_issue.id,
        expected_transaction_id: expected.id
      })

      for {invoice, reason} <- [
            {correction, "A correction is settled with the invoice it corrects."},
            {paid_on_issue, "Link the transfer to its expected payment instead."}
          ] do
        assert {:error, error} =
                 Invoicing.connect_sales_invoice_transactions(invoice, [transfer.id], scope: scope)

        assert Exception.message(error) =~ reason
        assert linked_to_sale(invoice, scope) == []
      end
    end

    test "a cancelled sale that was paid takes its refund, and an unlinked payment comes back",
         %{scope: scope, transfer: transfer, sale: sale} do
      Invoicing.connect_sales_invoice_transactions!(sale, [transfer.id], scope: scope)
      cancel_sale!(sale)

      refund =
        seed_sales_disconnect_transaction!(scope.tenant, %{amount: Money.new!("PLN", "-100.00")})

      Invoicing.connect_sales_invoice_transactions!(sale, [refund.id], scope: scope)
      assert linked_to_sale(sale, scope) == Enum.sort([transfer.id, refund.id])

      Invoicing.disconnect_all_sales_invoice_transactions!(sale, scope: scope)

      assert {:ok, _linked} =
               Invoicing.connect_transaction_to_invoices(transfer.id, [{:sales, sale.id}], scope)

      assert linked_to_sale(sale, scope) == [transfer.id]
    end

    test "a draft takes a payment", %{scope: scope, transfer: transfer} do
      draft = seed_sales_disconnect_invoice!(scope.tenant, %{invoice_number: nil})

      Invoicing.connect_sales_invoice_transactions!(draft, [transfer.id], scope: scope)
      assert linked_to_sale(draft, scope) == [transfer.id]
    end
  end

  # KSeF knows no cancellation: a correction to zero cancels the invoice.
  defp cancel_sale!(invoice) do
    seed_sales_disconnect_invoice!(invoice.organization_id, %{
      ksef_invoice_kind: :kor,
      ksef_number: "KSEF-CANCELLATION",
      corrected_invoice_id: invoice.id
    })
  end

  defp linked_to_sale(invoice, scope) do
    invoice.id
    |> Invoicing.get_sales_invoice!(load: [:transactions], scope: scope)
    |> Map.fetch!(:transactions)
    |> Enum.map(& &1.id)
    |> Enum.sort()
  end

  describe "get_logo_url/2" do
    test "returns nil when organization has no avatar blob" do
      user = admin_fixture()
      organization_id = user.member.organization_id

      assert Invoicing.get_logo_url(organization_id, scope: scope_for(user)) == nil
    end

    test "returns url when organization avatar blob is present" do
      user = admin_fixture()
      organization_id = user.member.organization_id
      scope = scope_for(user)

      blob = seed_blob!(organization_id, "org-logo.png", "org-logo-checksum")
      organization = Core.get_organization!(organization_id, scope: scope)

      # The seeded blob has no stored file to make the picture's copies from.
      Oban.Testing.with_testing_mode(:manual, fn ->
        Core.update_organization_avatar!(organization, %{avatar_blob_id: blob.id}, scope: scope)
      end)

      assert is_binary(Invoicing.get_logo_url(organization_id, scope: scope))
    end
  end

  defp seed_sales_disconnect_invoice!(organization_id, attrs \\ %{}) do
    Ash.Seed.seed!(
      SalesInvoice,
      Map.merge(
        %{
          invoice_number: "SI-DISCONNECT-#{System.unique_integer([:positive])}",
          buyer_full_name: "Disconnect Buyer",
          seller_display_name: "Our Company",
          sale_date: ~D[2024-06-10],
          issue_date: ~D[2024-06-10],
          due_date: ~D[2024-06-24],
          payment_method: :transfer,
          currency: "PLN",
          buyer_type: :company,
          organization_id: organization_id
        },
        attrs
      )
    )
  end

  defp seed_sales_disconnect_transaction!(organization_id, attrs \\ %{}) do
    unique = System.unique_integer([:positive])
    bank_account_id = bank_account_fixture_for_organization!(organization_id).id

    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          transaction_id: "TX-DISCONNECT-SALES-#{unique}",
          internal_transaction_id: "INT-TX-DISCONNECT-SALES-#{unique}",
          creditor_name: "Disconnect Buyer",
          creditor_account: "ACC123",
          debtor_name: "Our Company",
          debtor_account: "ACC456",
          amount: Money.new!("PLN", Decimal.new("100.00")),
          booking_date: ~D[2024-06-10],
          value_date: ~D[2024-06-10],
          remittance_information_unstructured: "Payment for disconnect test sales invoice",
          bank_account_id: bank_account_id,
          organization_id: organization_id
        },
        attrs
      )
    )
  end

  defp seed_cost_disconnect_invoice!(organization_id) do
    unique = System.unique_integer([:positive])

    blob =
      seed_blob!(
        organization_id,
        "disconnect_cost_invoice_#{unique}.pdf",
        "disconnect_cost_checksum_#{unique}"
      )

    Ash.Seed.seed!(CostInvoice, %{
      seller: "Disconnect Supplier",
      seller_display_name: "Disconnect Supplier",
      invoice_identifier: "CI-DISCONNECT-#{unique}",
      description: "Disconnect test invoice",
      sale_date: ~D[2024-06-12],
      issue_date: ~D[2024-06-12],
      due_date: ~D[2024-06-26],
      amount: Money.new!("PLN", Decimal.new("-50.00")),
      skip_invoicing: false,
      organization_id: organization_id,
      blob_id: blob.id
    })
  end

  defp seed_cost_disconnect_transaction!(organization_id, attrs \\ %{}) do
    unique = System.unique_integer([:positive])
    bank_account_id = bank_account_fixture_for_organization!(organization_id).id

    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          transaction_id: "TX-DISCONNECT-COST-#{unique}",
          internal_transaction_id: "INT-TX-DISCONNECT-COST-#{unique}",
          creditor_name: "Our Company",
          creditor_account: "ACC456",
          debtor_name: "Disconnect Supplier",
          debtor_account: "ACC789",
          amount: Money.new!("PLN", Decimal.new("50.00")),
          booking_date: ~D[2024-06-12],
          value_date: ~D[2024-06-12],
          remittance_information_unstructured: "Payment for disconnect test cost invoice",
          bank_account_id: bank_account_id,
          organization_id: organization_id
        },
        attrs
      )
    )
  end

  # Seed a blob record without triggering S3 upload — tests only need a DB record with an id.
  defp seed_blob!(organization_id, filename, checksum) do
    Ash.Seed.seed!(Blob, %{
      blob_path: "/test/path/#{filename}",
      blob_checksum: checksum,
      original_filename: filename,
      organization_id: organization_id
    })
  end
end
