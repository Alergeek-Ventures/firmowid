defmodule Firmowid.Invoicing.SettlementReferencesTest do
  @moduledoc """
  Checks that the database itself keeps transfers, forecasts and the parts of an invoice within one
  organization, whatever code writes them: hence the statements without Ash.
  """
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.ExpectedTransaction.Fulfilment
  alias Firmowid.Finances.Transaction
  alias Firmowid.Finances.TransactionProposal
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceCorrectionShare
  alias Firmowid.Invoicing.SalesInvoiceExpectedTransaction
  alias Firmowid.Invoicing.SalesInvoiceItem
  alias Firmowid.Invoicing.SalesInvoiceSettlementEntry
  alias Firmowid.Repo

  # What a record names, and what happens to it when that is deleted.
  @references [
    {"transactions", "bank_account_id", :account, "CASCADE"},
    {"transactions", "refunded_transaction_id", :transaction, "SET NULL (refunded_transaction_id)"},
    {"transaction_proposals", "transaction_id", :transaction, "CASCADE"},
    {"transaction_proposals", "cost_invoice_id", :cost_invoice, "CASCADE"},
    {"transaction_proposals", "sales_invoice_id", :invoice, "CASCADE"},
    {"expected_transactions", "bank_account_id", :account, "CASCADE"},
    {"expected_transaction_fulfilments", "expected_transaction_id", :forecast, "CASCADE"},
    {"expected_transaction_fulfilments", "transaction_id", :transaction, "CASCADE"},
    {"sales_invoices", "corrected_invoice_id", :invoice, "RESTRICT"},
    {"sales_invoice_items", "sales_invoice_id", :invoice, "CASCADE"},
    {"sales_invoice_settlement_entries", "sales_invoice_id", :invoice, "CASCADE"},
    {"sales_invoice_settlement_entries", "advance_invoice_id", :invoice, "SET NULL (advance_invoice_id)"},
    {"sales_invoice_correction_shares", "correction_id", :invoice, "CASCADE"},
    {"sales_invoice_correction_shares", "sales_invoice_id", :invoice, "CASCADE"},
    {"sales_invoices_expected_transactions", "sales_invoice_id", :invoice, "CASCADE"},
    {"sales_invoices_expected_transactions", "expected_transaction_id", :forecast, "CASCADE"}
  ]

  test "refuses a record of another organization" do
    own = records!()
    link!(own)
    other = records!()

    for {table, column, record, _on_delete} <- @references do
      error =
        assert_raise Postgrex.Error, fn ->
          Repo.query!("UPDATE #{table} SET #{column} = $1 WHERE organization_id = $2", [
            Ecto.UUID.dump!(other[record].id),
            Ecto.UUID.dump!(own.organization_id)
          ])
        end

      assert error.postgres.code == :foreign_key_violation

      assert error.postgres.constraint in [
               "#{table}_#{column}_fkey",
               "sales_invoices_expected_transactions_expected_fkey"
             ]
    end
  end

  test "states what happens when a named record is deleted" do
    for {table, column, _record, on_delete} <- @references do
      %{rows: [[definition]]} =
        Repo.query!(
          """
          SELECT pg_get_constraintdef(pg_constraint.oid)
          FROM pg_constraint
          JOIN pg_attribute ON attrelid = conrelid AND attnum = conkey[1]
          WHERE contype = 'f' AND conrelid = $1::text::regclass AND attname = $2
          """,
          [table, column]
        )

      assert String.ends_with?(definition, "ON DELETE #{on_delete}"),
             "#{table}.#{column}: #{definition}"
    end
  end

  defp records! do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    account = bank_account_fixture!(admin)

    forecast = %{
      bank_account_id: account.id,
      amount: Money.new!(:PLN, "-100.00"),
      date: ~D[2026-12-01],
      description: "Czynsz"
    }

    then(
      %{
        organization_id: organization_id,
        account: account,
        transaction: seed!(Transaction, organization_id, transaction(account)),
        forecast: seed!(ExpectedTransaction, organization_id, forecast),
        cost_invoice: seed!(CostInvoice, organization_id, %{amount: Money.new!(:PLN, "-100.00")}),
        invoice: seed!(SalesInvoice, organization_id, %{}),
        advance: seed!(SalesInvoice, organization_id, %{})
      },
      &Map.put(
        &1,
        :correction,
        seed!(SalesInvoice, organization_id, %{corrected_invoice_id: &1.invoice.id})
      )
    )
  end

  # One row of every table, naming records of the same organization.
  defp link!(own) do
    refund =
      seed!(
        Transaction,
        own.organization_id,
        Map.put(transaction(own.account), :refunded_transaction_id, own.transaction.id)
      )

    for {resource, attrs} <- [
          {TransactionProposal,
           %{
             transaction_id: refund.id,
             cost_invoice_id: own.cost_invoice.id,
             sales_invoice_id: own.invoice.id,
             kind: :connect_invoice,
             reason: :invoice_match,
             fingerprint: "invoice"
           }},
          {Fulfilment, %{expected_transaction_id: own.forecast.id, transaction_id: refund.id}},
          {SalesInvoiceItem,
           %{
             sales_invoice_id: own.invoice.id,
             index: 0,
             name: "Usługa",
             quantity: 1,
             unit: "szt.",
             unit_price: 100
           }},
          {SalesInvoiceSettlementEntry,
           %{
             sales_invoice_id: own.invoice.id,
             advance_invoice_id: own.advance.id,
             index: 0,
             kind: :deduction,
             amount: 10,
             reason: "Zaliczka"
           }},
          {SalesInvoiceCorrectionShare,
           %{
             correction_id: own.correction.id,
             sales_invoice_id: own.invoice.id,
             net: 1,
             vat: 0,
             gross: 1
           }},
          {SalesInvoiceExpectedTransaction, %{sales_invoice_id: own.invoice.id, expected_transaction_id: own.forecast.id}}
        ],
        do: seed!(resource, own.organization_id, attrs)
  end

  defp transaction(account) do
    %{
      bank_account_id: account.id,
      amount: Money.new!(:PLN, "-100.00"),
      booking_date: ~D[2026-12-01],
      value_date: ~D[2026-12-01],
      internal_transaction_id: Ash.UUID.generate()
    }
  end

  defp seed!(resource, organization_id, attrs),
    do: Ash.Seed.seed!(resource, Map.put(attrs, :organization_id, organization_id), tenant: organization_id)
end
