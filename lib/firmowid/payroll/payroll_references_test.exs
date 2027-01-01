defmodule Firmowid.Payroll.PayrollReferencesTest do
  @moduledoc """
  Checks that the database itself keeps payroll records and salary transfers within one organization,
  whatever code writes them: hence the statements without Ash.
  """
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Blobs.Blob
  alias Firmowid.Finances.Transaction
  alias Firmowid.Finances.TransactionProposal
  alias Firmowid.Payroll.MemberPayrollInput
  alias Firmowid.Payroll.MemberTaxDeclaration
  alias Firmowid.Payroll.UserEmploymentContract
  alias Firmowid.Payroll.UserSalary
  alias Firmowid.Repo

  @references [
    {"user_salaries", "member_id", :member},
    {"user_salaries", "employment_contract_id", :contract},
    {"user_employment_contracts", "member_id", :member},
    {"user_employment_contracts", "blob_id", :blob},
    {"member_payroll_inputs", "member_id", :member},
    {"member_payroll_inputs", "source_blob_id", :blob},
    {"member_tax_declarations", "member_id", :member},
    {"member_tax_declarations", "source_blob_id", :blob},
    {"transactions", "salary_member_id", :member},
    {"transaction_proposals", "salary_member_id", :member}
  ]

  setup do
    %{own: records!(), other: records!()}
  end

  test "refuses a member, a contract or a file of another organization", %{own: own, other: other} do
    for {table, column, record} <- @references do
      error =
        assert_raise Postgrex.Error, fn ->
          Repo.query!("UPDATE #{table} SET #{column} = $1 WHERE organization_id = $2", [
            Ecto.UUID.dump!(other[record].id),
            Ecto.UUID.dump!(own.organization_id)
          ])
        end

      assert error.postgres.constraint == "#{table}_#{column}_fkey"
    end
  end

  test "deleting a file or a member keeps the records that outlive them in their organization", %{
    own: own
  } do
    refuses_delete!("blobs", own.blob, "user_employment_contracts_blob_id_fkey")

    refuses_delete!(
      "user_employment_contracts",
      own.contract,
      "user_salaries_employment_contract_id_fkey"
    )

    Repo.query!("UPDATE user_employment_contracts SET blob_id = NULL")
    delete!("blobs", own.blob)

    assert column("member_payroll_inputs", "source_blob_id", own) == [nil]
    assert column("member_tax_declarations", "source_blob_id", own) == [nil]

    delete!("members", own.member)

    assert column("transactions", "salary_member_id", own) == [nil]
    assert column("transaction_proposals", "salary_member_id", own) == [nil]

    for table <-
          ~w(user_salaries user_employment_contracts member_payroll_inputs member_tax_declarations),
        do: assert(column(table, "member_id", own) == [])
  end

  defp refuses_delete!(table, record, constraint) do
    error = assert_raise Postgrex.Error, fn -> delete!(table, record) end
    assert error.postgres.constraint == constraint
  end

  defp delete!(table, record), do: Repo.query!("DELETE FROM #{table} WHERE id = $1", [Ecto.UUID.dump!(record.id)])

  defp column(table, column, %{organization_id: organization_id}) do
    List.flatten(
      Repo.query!("SELECT #{column} FROM #{table} WHERE organization_id = $1", [
        Ecto.UUID.dump!(organization_id)
      ]).rows
    )
  end

  defp records! do
    admin = admin_fixture()
    member = admin.member
    organization_id = member.organization_id

    seed! =
      &Ash.Seed.seed!(&1, Map.put(&2, :organization_id, organization_id), tenant: organization_id)

    blob =
      seed!.(Blob, %{
        blob_path: "umowy/#{Ash.UUID.generate()}.pdf",
        blob_checksum: Ash.UUID.generate(),
        original_filename: "umowa.pdf"
      })

    contract =
      seed!.(UserEmploymentContract, %{
        member_id: member.id,
        blob_id: blob.id,
        starts_at: ~D[2026-12-01]
      })

    seed!.(UserSalary, %{
      member_id: member.id,
      employment_contract_id: contract.id,
      hourly_rate: Decimal.new(100),
      starts_at: ~U[2026-12-01 00:00:00Z]
    })

    seed!.(MemberPayrollInput, %{
      member_id: member.id,
      source_blob_id: blob.id,
      salary_month: ~D[2026-12-01]
    })

    seed!.(MemberTaxDeclaration, %{member_id: member.id, source_blob_id: blob.id})

    transaction =
      seed!.(Transaction, %{
        bank_account_id: bank_account_fixture!(admin).id,
        amount: Money.new!(:PLN, "-100.00"),
        booking_date: ~D[2026-12-01],
        value_date: ~D[2026-12-01],
        internal_transaction_id: Ash.UUID.generate(),
        salary_member_id: member.id
      })

    seed!.(TransactionProposal, %{
      transaction_id: transaction.id,
      salary_member_id: member.id,
      kind: :salary,
      reason: :payout_account,
      fingerprint: "salary"
    })

    %{organization_id: organization_id, member: member, blob: blob, contract: contract}
  end
end
