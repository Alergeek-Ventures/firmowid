defmodule Firmowid.Invoicing.Actions.SendPaymentReminderTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.Test.Support.SalesInvoiceEmailTestHelpers

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  setup_all do
    configure_test_adapters()
  end

  @moduletag :capture_log

  setup do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    scope = Scope.new!(owner, owner.member.organization_id)

    counterparty =
      valid_counterparty_fixture!(owner, %{email: "client@example.com", country: "PL"})

    %{owner: owner, scope: scope, counterparty: counterparty}
  end

  test "a partly paid overdue invoice queues one reminder to the buyer, and a second one today is refused",
       %{owner: owner, scope: scope, counterparty: counterparty} do
    invoice = overdue_invoice!(scope, counterparty)
    pay!(owner, scope, invoice, "100.00")

    Oban.Testing.with_testing_mode(:manual, fn ->
      assert {:ok, %{invoice_id: invoice_id, recipient_email: "client@example.com"}} =
               send_reminder(invoice, "client@example.com", scope)

      assert invoice_id == invoice.id

      assert_enqueued_email_job(invoice, :reminder)
      assert :ok = perform_sales_invoice_email_job(invoice, :reminder)
    end)

    [delivery] = email_deliveries_for(invoice, processor_scope(scope))

    assert_sent_delivery(delivery, %{
      sales_invoice_id: invoice.id,
      delivery_type: :reminder,
      recipient_email: "client@example.com"
    })

    assert {:error, error} = send_reminder(invoice, "client@example.com", scope)
    assert Exception.message(error) =~ "already sent to this address today"
  end

  test "a paid invoice gets no reminder", %{
    owner: owner,
    scope: scope,
    counterparty: counterparty
  } do
    invoice = overdue_invoice!(scope, counterparty)
    pay!(owner, scope, invoice, "123.00")

    assert {:error, error} = send_reminder(invoice, "client@example.com", scope)
    assert Exception.message(error) =~ "not waiting for an overdue payment"

    Oban.Testing.with_testing_mode(:manual, fn ->
      refute_enqueued_email_job(invoice, :reminder)
    end)
  end

  test "another address than the buyer's is refused", %{scope: scope, counterparty: counterparty} do
    invoice = overdue_invoice!(scope, counterparty)

    assert {:error, _error} = send_reminder(invoice, "other@example.com", scope)

    Oban.Testing.with_testing_mode(:manual, fn ->
      refute_enqueued_email_job(invoice, :reminder)
    end)
  end

  defp processor_scope(scope) do
    %Scope{
      actor: %SystemActor{org_id: scope.tenant, role: :sales_invoice_processor},
      tenant: scope.tenant
    }
  end

  defp send_reminder(invoice, address, scope) do
    Oban.Testing.with_testing_mode(:manual, fn ->
      Invoicing.send_sales_invoice_payment_reminder(invoice.id, address, scope: scope)
    end)
  end

  defp overdue_invoice!(scope, counterparty, attributes \\ %{}) do
    attrs =
      base_invoice_attrs()
      |> Map.merge(%{
        organization_id: scope.tenant,
        counterparty_id: counterparty.id,
        buyer_country: "PL",
        currency: "PLN",
        ksef_number: "KSEF-#{System.unique_integer([:positive])}",
        ksef_invoice_kind: :vat,
        due_date: Date.add(LocalDate.today(), -1),
        payment_method: :transfer,
        sales_invoice_items: [base_item_attrs(%{organization_id: scope.tenant})]
      })
      |> Map.merge(attributes)

    Ash.Seed.seed!(SalesInvoice, attrs)
  end

  defp pay!(owner, scope, invoice, amount) do
    account = bank_account_fixture!(owner)

    transaction =
      Ash.Seed.seed!(Transaction, %{
        organization_id: scope.tenant,
        bank_account_id: account.id,
        amount: Money.new!(:PLN, amount),
        booking_date: LocalDate.today(),
        value_date: LocalDate.today(),
        debtor_name: "Acme Sp. z o.o.",
        remittance_information_unstructured: "Zapłata"
      })

    Invoicing.connect_sales_invoice_transactions!(invoice, [transaction.id], scope: scope)
  end
end
