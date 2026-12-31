defmodule Firmowid.Invoicing.SalesInvoiceReminderEmailFlowTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.Test.Support.SalesInvoiceEmailTestHelpers

  alias Firmowid.Core
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  setup_all do
    configure_test_adapters()
  end

  @moduletag :capture_log

  describe "sales invoice reminder email flow" do
    test "overdue unpaid latest invoice flow sends the first reminder" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = mini_admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        invoice =
          confirmed_sales_invoice_fixture!(admin, processor_scope, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -1)
          })

        assert 1 == run_reminder_scan!(processor_scope)
        assert_enqueued_email_job(invoice, :reminder)
        assert :ok = perform_sales_invoice_email_job(invoice, :reminder)

        [delivery] = email_deliveries_for(invoice, processor_scope)

        assert_sent_delivery(delivery, %{
          sales_invoice_id: invoice.id,
          delivery_type: :reminder,
          recipient_email: counterparty.email
        })
      end)
    end

    test "reminders outside the plan or turned off by the admin flow sends no reminder" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        # A new company is on the free plan, which has no payment reminders.
        admin = admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        organization =
          Core.get_organization!(admin.member.organization_id, scope: scope_for(admin))

        invoice =
          confirmed_sales_invoice_fixture!(admin, processor_scope, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -1)
          })

        assert 0 == run_reminder_scan!(processor_scope)
        refute_enqueued_email_job(invoice, :reminder)

        organization =
          organization
          |> Ash.Seed.update!(%{billing_plan: :mini})
          |> Core.set_organization_payment_reminders!(false, scope: scope_for(admin))

        assert 0 == run_reminder_scan!(processor_scope)
        refute_enqueued_email_job(invoice, :reminder)

        Core.set_organization_payment_reminders!(organization, true, scope: scope_for(admin))

        assert 1 == run_reminder_scan!(processor_scope)
        assert_enqueued_email_job(invoice, :reminder)
      end)
    end

    test "invoice due today or later flow does not send a reminder" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = mini_admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        due_today =
          confirmed_sales_invoice_fixture!(admin, processor_scope, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.utc_today()
          })

        due_later =
          confirmed_sales_invoice_fixture!(admin, processor_scope, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), 1)
          })

        assert 0 == run_reminder_scan!(processor_scope)
        refute_enqueued_email_job(due_today, :reminder)
        refute_enqueued_email_job(due_later, :reminder)
        assert [] == email_deliveries_for(due_today, processor_scope)
        assert [] == email_deliveries_for(due_later, processor_scope)
      end)
    end

    test "sent reminder cadence flow waits seven days before sending another reminder" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = mini_admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        recent_invoice =
          confirmed_sales_invoice_fixture!(admin, processor_scope, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -10)
          })

        due_invoice =
          confirmed_sales_invoice_fixture!(admin, processor_scope, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -10)
          })

        seed_sent_reminder!(recent_invoice, DateTime.shift(DateTime.utc_now(:second), day: -6))
        seed_sent_reminder!(due_invoice, DateTime.shift(DateTime.utc_now(:second), week: -1))

        assert 1 == run_reminder_scan!(processor_scope)
        refute_enqueued_email_job(recent_invoice, :reminder)
        assert_enqueued_email_job(due_invoice, :reminder)
        assert :ok = perform_sales_invoice_email_job(due_invoice, :reminder)

        assert [:reminder] == delivery_types_for(recent_invoice, processor_scope)
        assert [:reminder, :reminder] == delivery_types_for(due_invoice, processor_scope)
      end)
    end

    test "paid invoice flow does not send a reminder" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = mini_admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        invoice =
          confirmed_sales_invoice_fixture!(admin, processor_scope, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -1)
          })

        paid_transaction_fixture!(admin, invoice)

        assert 0 == run_reminder_scan!(processor_scope)
        refute_enqueued_email_job(invoice, :reminder)
        assert [] == email_deliveries_for(invoice, processor_scope)
      end)
    end

    test "partly paid invoice flow does not send a reminder" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = mini_admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        invoice =
          confirmed_sales_invoice_fixture!(admin, processor_scope, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -1)
          })

        paid_transaction_fixture!(admin, invoice, Money.new!(invoice.currency, "1.00"))

        assert %{reconciliation_status: :pending} =
                 Ash.load!(invoice, :reconciliation_status, scope: scope_for(admin))

        assert 0 == run_reminder_scan!(processor_scope)
        refute_enqueued_email_job(invoice, :reminder)
      end)
    end

    test "invoice without KSeF number flow does not send a reminder" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = mini_admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        invoice =
          sales_invoice_fixture!(admin, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -1)
          })

        assert 0 == run_reminder_scan!(processor_scope)
        refute_enqueued_email_job(invoice, :reminder)
        assert [] == email_deliveries_for(invoice, processor_scope)
      end)
    end

    test "skipped invoice flow does not send a reminder" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = mini_admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        invoice =
          confirmed_sales_invoice_fixture!(admin, processor_scope, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -1),
            skip_invoicing: true
          })

        assert 0 == run_reminder_scan!(processor_scope)
        refute_enqueued_email_job(invoice, :reminder)
        assert [] == email_deliveries_for(invoice, processor_scope)
      end)
    end

    test "correction chain flow sends reminder only for latest invoice" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = mini_admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        original =
          confirmed_sales_invoice_fixture!(admin, processor_scope, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -10)
          })

        correction =
          admin
          |> sales_invoice_correction_fixture!(original, %{
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -1)
          })
          |> confirm_invoice_in_ksef!(processor_scope, correction_locked_at())

        assert 1 == run_reminder_scan!(processor_scope)
        refute_enqueued_email_job(original, :reminder)
        assert_enqueued_email_job(correction, :reminder)
        assert :ok = perform_sales_invoice_email_job(correction, :reminder)

        assert [] == delivery_types_for(original, processor_scope)
        assert [:reminder] == delivery_types_for(correction, processor_scope)
      end)
    end

    for paid_document <- [:original, :previous_correction] do
      test "correction flow does not send a reminder when #{paid_document} is paid" do
        Oban.Testing.with_testing_mode(:manual, fn ->
          admin = mini_admin_fixture()
          processor_scope = processor_scope(admin.member.organization_id)
          counterparty = valid_counterparty_fixture!(admin)

          original =
            confirmed_sales_invoice_fixture!(admin, processor_scope, %{
              counterparty_id: counterparty.id,
              should_send_emails: true,
              due_date: Date.add(Date.utc_today(), -10)
            })

          paid_invoice =
            case unquote(paid_document) do
              :original ->
                original

              :previous_correction ->
                admin
                |> sales_invoice_correction_fixture!(original, %{should_send_emails: true})
                |> confirm_invoice_in_ksef!(processor_scope, correction_locked_at())
            end

          paid_transaction_fixture!(admin, paid_invoice)

          correction =
            admin
            |> sales_invoice_correction_fixture!(original, %{should_send_emails: true})
            |> confirm_invoice_in_ksef!(
              processor_scope,
              DateTime.shift(correction_locked_at(), second: 10)
            )

          assert 0 == run_reminder_scan!(processor_scope)
          refute_enqueued_email_job(original, :reminder)
          refute_enqueued_email_job(correction, :reminder)
          assert [] == email_deliveries_for(correction, processor_scope)
        end)
      end
    end

    test "correction flow sends no reminder while the original invoice is skipped" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = mini_admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        original =
          confirmed_sales_invoice_fixture!(admin, processor_scope, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -10)
          })

        correction =
          admin
          |> sales_invoice_correction_fixture!(original, %{should_send_emails: true})
          |> confirm_invoice_in_ksef!(processor_scope, correction_locked_at())

        skipped = Invoicing.skip_sales_invoice!(original, scope: scope_for(admin))

        assert 0 == run_reminder_scan!(processor_scope)
        refute_enqueued_email_job(original, :reminder)
        refute_enqueued_email_job(correction, :reminder)

        Invoicing.restore_sales_invoice!(skipped, scope: scope_for(admin))

        assert 1 == run_reminder_scan!(processor_scope)
        refute_enqueued_email_job(original, :reminder)
        assert_enqueued_email_job(correction, :reminder)
      end)
    end

    test "zero-value correction flow does not send a reminder" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = mini_admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        original =
          confirmed_sales_invoice_fixture!(admin, processor_scope, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -10)
          })

        correction =
          admin
          |> sales_invoice_correction_fixture!(original, %{
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -1),
            sales_invoice_items: [base_item_attrs(%{quantity: Decimal.new(0)})]
          })
          |> confirm_invoice_in_ksef!(processor_scope, correction_locked_at())

        assert 0 == run_reminder_scan!(processor_scope)
        refute_enqueued_email_job(original, :reminder)
        refute_enqueued_email_job(correction, :reminder)
        assert [] == email_deliveries_for(original, processor_scope)
        assert [] == email_deliveries_for(correction, processor_scope)
      end)
    end

    test "correction flow resets reminder cadence from the original invoice" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = mini_admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        original =
          confirmed_sales_invoice_fixture!(admin, processor_scope, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -10)
          })

        seed_sent_reminder!(original, DateTime.shift(DateTime.utc_now(:second), day: -1))

        correction =
          admin
          |> sales_invoice_correction_fixture!(original, %{
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -1)
          })
          |> confirm_invoice_in_ksef!(processor_scope, correction_locked_at())

        assert 1 == run_reminder_scan!(processor_scope)
        refute_enqueued_email_job(original, :reminder)
        assert_enqueued_email_job(correction, :reminder)
        assert :ok = perform_sales_invoice_email_job(correction, :reminder)

        assert [:reminder] == delivery_types_for(original, processor_scope)
        assert [:reminder] == delivery_types_for(correction, processor_scope)
      end)
    end

    test "latest failed delivery flow blocks reminder email" do
      Oban.Testing.with_testing_mode(:manual, fn ->
        admin = mini_admin_fixture()
        processor_scope = processor_scope(admin.member.organization_id)
        counterparty = valid_counterparty_fixture!(admin)

        invoice =
          confirmed_sales_invoice_fixture!(admin, processor_scope, %{
            counterparty_id: counterparty.id,
            should_send_emails: true,
            due_date: Date.add(Date.utc_today(), -1)
          })

        seed_email_delivery!(invoice, %{
          delivery_type: :basic,
          status: :failed,
          recipient_email: counterparty.email,
          error_message: "Previous delivery failed",
          failed_at: DateTime.utc_now(:second)
        })

        assert 0 == run_reminder_scan!(processor_scope)
        refute_enqueued_email_job(invoice, :reminder)
        assert [:basic] == delivery_types_for(invoice, processor_scope)
      end)
    end
  end

  defp scope_for(user), do: %Scope{actor: user, tenant: user.member.organization_id}

  # Payment reminders start on the mini plan.
  defp mini_admin_fixture do
    admin = admin_fixture()

    admin.member.organization_id
    |> Core.get_organization!(authorize?: false)
    |> Ash.Seed.update!(%{billing_plan: :mini})

    admin
  end

  defp processor_scope(organization_id) do
    %Scope{
      actor: %SystemActor{org_id: organization_id, role: :sales_invoice_processor},
      tenant: organization_id
    }
  end

  defp sales_invoice_fixture!(user, attrs) do
    attrs = Map.merge(base_invoice_attrs(), attrs)
    InvoicingFixtures.seed_sales_invoice!(attrs, scope: scope_for(user))
  end

  defp confirmed_sales_invoice_fixture!(user, processor_scope, attrs) do
    user
    |> sales_invoice_fixture!(attrs)
    |> confirm_invoice_in_ksef!(processor_scope)
  end

  defp sales_invoice_correction_fixture!(user, original, attrs) do
    attrs =
      Map.merge(
        %{
          original_invoice_id: original.id,
          invoice_number: "FK/#{System.unique_integer([:positive])}",
          issue_date: Date.utc_today(),
          sale_date: Date.utc_today(),
          due_date: Date.add(Date.utc_today(), -1),
          correction_reason: "Reminder flow test correction",
          sales_invoice_items: [base_item_attrs(%{name: "Corrected service"})]
        },
        attrs
      )

    InvoicingFixtures.connect_ksef!(user.member.organization_id)
    Invoicing.correct_sales_invoice!(attrs, scope: scope_for(user))
  end

  defp confirm_invoice_in_ksef!(invoice, scope, locked_at \\ DateTime.utc_now(:second)) do
    invoice
    |> Ash.Seed.update!(%{locked_at: locked_at})
    |> Invoicing.confirm_sales_invoice_in_ksef!(
      %{
        ksef_number: "KSEF-#{System.unique_integer([:positive])}",
        ksef_invoice_checksum: "verified-hash-#{System.unique_integer([:positive])}"
      },
      scope: scope
    )
  end

  defp correction_locked_at do
    DateTime.shift(DateTime.utc_now(:second), second: 10)
  end

  defp run_reminder_scan!(scope) do
    SalesInvoice.dispatch_overdue_sales_invoice_reminders!(scope: scope)
  end

  defp seed_sent_reminder!(invoice, sent_at) do
    seed_email_delivery!(invoice, %{
      delivery_type: :reminder,
      status: :sent,
      recipient_email: "billing@example.com",
      resend_email_id: "resend-#{System.unique_integer([:positive])}",
      sent_at: sent_at
    })
  end

  defp paid_transaction_fixture!(user, invoice, part \\ nil) do
    bank_account =
      Ash.Seed.seed!(BankAccount, %{
        organization_id: user.member.organization_id,
        iban: "PL#{[:positive] |> System.unique_integer() |> Integer.to_string() |> String.pad_leading(26, "0")}",
        institution_name: "Manual",
        owner_name: "Test Owner",
        currency: invoice.currency,
        name: "Payment account #{System.unique_integer([:positive])}",
        is_default: false
      })

    transaction =
      Ash.Seed.seed!(Transaction, %{
        organization_id: user.member.organization_id,
        bank_account_id: bank_account.id,
        transaction_id: "tx-#{System.unique_integer([:positive])}",
        internal_transaction_id: "internal-tx-#{System.unique_integer([:positive])}",
        creditor_name: invoice.seller_display_name,
        creditor_account: invoice.seller_account_number,
        debtor_name: invoice.buyer_full_name,
        debtor_account: "DE00123456781234567812",
        amount: Money.new!(invoice.currency, Decimal.new("100.00")),
        booking_date: Date.utc_today(),
        value_date: Date.utc_today(),
        remittance_information_unstructured: invoice.invoice_number,
        skip_invoicing: false
      })

    Ash.Seed.seed!(SalesInvoiceTransaction, %{
      organization_id: user.member.organization_id,
      sales_invoice_id: invoice.id,
      transaction_id: transaction.id,
      amount: part
    })
  end
end
