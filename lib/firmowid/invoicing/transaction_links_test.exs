defmodule Firmowid.Invoicing.TransactionLinksTest do
  @moduledoc """
  Checks what the database itself guarantees about the links of invoices and transfers, whatever code
  writes them: hence the statements without Ash.
  """
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Repo

  setup do
    %{own: records!(), other: records!()}
  end

  for {table, invoices, invoice_key} <- [
        {"cost_invoices_transactions", "cost_invoices", :cost_invoice_id},
        {"sales_invoices_transactions", "sales_invoices", :sales_invoice_id}
      ] do
    describe table do
      @describetag table: table, invoices: invoices, invoice_key: invoice_key

      test "keeps a link within one organization until its transfer or invoice is deleted",
           context do
        %{own: own, other: other, table: table, invoices: invoices} = context

        for {records, deleted} <- [{own, "transactions"}, {other, invoices}] do
          link!(context, records.organization_id, records, records)
          assert links(table, records) == 1

          Repo.query!("DELETE FROM #{deleted} WHERE id = $1", [
            Ecto.UUID.dump!(records[deleted].id)
          ])

          assert links(table, records) == 0
        end
      end

      test "refuses an invoice or a transfer of another organization", context do
        %{own: own, other: other, table: table, invoice_key: invoice_key} = context

        for {invoice_owner, transfer_owner, key} <- [
              {other, own, invoice_key},
              {own, other, :transaction_id}
            ] do
          error =
            assert_raise Postgrex.Error, fn ->
              link!(context, own.organization_id, invoice_owner, transfer_owner)
            end

          assert error.postgres.constraint == "#{table}_#{key}_fkey"
        end
      end

      test "refuses a negative part of an invoice", %{own: own, table: table} = context do
        error =
          assert_raise Postgrex.Error, fn ->
            link!(context, own.organization_id, own, own, "-0.01")
          end

        assert error.postgres.constraint == "#{table}_amount_not_negative"
      end
    end
  end

  defp link!(context, organization_id, invoice_owner, transfer_owner, amount \\ "1.00") do
    Repo.query!(
      """
      INSERT INTO #{context.table} (organization_id, #{context.invoice_key}, transaction_id, amount)
      VALUES ($1, $2, $3, ROW('PLN', $4::numeric)::money_with_currency)
      """,
      Enum.map(
        [organization_id, invoice_owner[context.invoices].id, transfer_owner["transactions"].id],
        &Ecto.UUID.dump!/1
      ) ++ [Decimal.new(amount)]
    )
  end

  defp links(table, %{organization_id: organization_id}) do
    %{rows: [[count]]} =
      Repo.query!("SELECT count(*) FROM #{table} WHERE organization_id = $1", [
        Ecto.UUID.dump!(organization_id)
      ])

    count
  end

  # The records are kept under the names of their tables.
  defp records! do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    account = bank_account_fixture!(admin)

    transaction = %{
      bank_account_id: account.id,
      amount: Money.new!(:PLN, "-100.00"),
      booking_date: ~D[2026-12-01],
      value_date: ~D[2026-12-01],
      internal_transaction_id: Ash.UUID.generate()
    }

    %{
      :organization_id => organization_id,
      "transactions" => seed!(Transaction, organization_id, transaction),
      "cost_invoices" => seed!(CostInvoice, organization_id, %{amount: Money.new!(:PLN, "-100.00")}),
      "sales_invoices" => seed!(SalesInvoice, organization_id, %{})
    }
  end

  defp seed!(resource, organization_id, attrs),
    do: Ash.Seed.seed!(resource, Map.put(attrs, :organization_id, organization_id), tenant: organization_id)
end
