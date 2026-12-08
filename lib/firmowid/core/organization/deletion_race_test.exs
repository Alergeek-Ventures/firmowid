defmodule Firmowid.Core.Organization.DeletionRaceTest do
  @moduledoc """
  Checks that deleting a company and the writes in it take the company's row first
  (see the lock order in `Firmowid.Core`). A write that has locked one of the
  company's rows (a transaction, an invoice, a member) goes on to reference the
  company or update its row. As the write took the company's row before its own, the
  deletion waits for the write instead of holding the company's row while the write
  waits for it.

  Each race pauses the application path right after it locked its row, lets the
  deletion block behind it, and then resumes the path. The deletion finishes and the
  path ends before it or fails cleanly, never with a deadlock.
  """

  # The races need independent connections; sandboxed async tests can exhaust the pool.
  use Firmowid.DataCase, async: false

  import ExUnit.CaptureLog
  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.Test.Support.LockRace

  alias Ecto.Adapters.SQL.Sandbox
  alias Firmowid.Analysis.EntityTag
  alias Firmowid.Blobs.Blob
  alias Firmowid.Core
  alias Firmowid.Core.Organization
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Repo
  alias Firmowid.Scope

  @timeout 10_000

  test "deleting a company waits for a concurrent match of a transaction to a sales invoice" do
    data = committed_sales_match()

    # The match holds the transaction it checked for availability and has not written the
    # join row referencing the company yet.
    {match_backend, match} =
      paused_with_backend(["\"transactions\"", "FOR UPDATE"], fn ->
        invoice = Invoicing.get_sales_invoice!(data.invoice.id, scope: scope_for(data.owner))

        Invoicing.connect_sales_invoice_transactions(invoice, [data.transaction.id], scope: scope_for(data.owner))
      end)

    {deletion, deletion_backend} = block_deletion(data)
    assert_waiting_for(deletion_backend, match_backend, "transactions")

    match_result = resume(match)
    deletion_result = Task.await(deletion, @timeout)

    assert :ok = deletion_result
    assert_clean(match_result)
    assert match?({:ok, {:ok, %SalesInvoice{}}}, match_result) or rejected?(match_result)
  end

  test "deleting a company waits for a concurrent match of a transaction to a cost invoice" do
    data = committed_cost_match()

    {match_backend, match} =
      paused_with_backend(["\"transactions\"", "FOR UPDATE"], fn ->
        invoice = Invoicing.get_cost_invoice!(data.invoice.id, scope: scope_for(data.owner))

        Invoicing.connect_cost_invoice_transactions(invoice, [data.transaction.id], scope: scope_for(data.owner))
      end)

    {deletion, deletion_backend} = block_deletion(data)
    assert_waiting_for(deletion_backend, match_backend, "transactions")

    match_result = resume(match)
    deletion_result = Task.await(deletion, @timeout)

    assert :ok = deletion_result
    assert_clean(match_result)
    assert match?({:ok, {:ok, %CostInvoice{}}}, match_result) or rejected?(match_result)
  end

  test "deleting a company waits for a concurrent change of a bank transaction's category" do
    data = committed_transaction()

    # The change holds the transaction whose tags it replaces and has not written the tag
    # referencing the company yet.
    {change_backend, change} =
      paused_with_backend(["\"transactions\"", "FOR UPDATE"], fn ->
        EntityTag.set_entity_category(
          %{entity_type: :transaction, resource_id: data.transaction.id, kind: :company},
          scope: scope_for(data.owner)
        )
      end)

    {deletion, deletion_backend} = block_deletion(data)
    assert_waiting_for(deletion_backend, change_backend, "transactions")

    change_result = resume(change)
    deletion_result = Task.await(deletion, @timeout)

    assert :ok = deletion_result
    assert_clean(change_result)
    assert match?({:ok, {:ok, [%EntityTag{}]}}, change_result) or rejected?(change_result)
  end

  test "deleting a company waits for a concurrent issuance of a domestic invoice" do
    data = committed_poland_draft()
    # The issuance runs on its own connection, so the fixture commits the KSeF credential
    # and the stub is registered here, where the paused task's caller chain finds it.
    InvoicingFixtures.accept_ksef_submissions!(data.organization_id)

    # The issuance holds the invoice and has not remembered the cash accounting on the
    # company, which updates the company's row.
    {issuance_backend, issuance} =
      paused_with_backend(["\"sales_invoices\"", "FOR UPDATE"], fn ->
        Invoicing.finalize_sales_invoice_draft(
          data.invoice,
          %{invoice_number: "FV/#{System.unique_integer([:positive])}"},
          scope: scope_for(data.owner)
        )
      end)

    {deletion, deletion_backend} = block_deletion(data)
    assert_waiting_for(deletion_backend, issuance_backend, "sales_invoices")

    issuance_result = resume(issuance)
    deletion_result = Task.await(deletion, @timeout)

    assert :ok = deletion_result
    assert_clean(issuance_result)
    assert match?({:ok, {:ok, %SalesInvoice{}}}, issuance_result) or rejected?(issuance_result)
  end

  test "deleting a company waits for a concurrent plan change from the admin panel" do
    data = committed_organization()

    # The admin panel changes the plan without a tenant. The plan change holds the
    # company's members and has not updated its row yet.
    {plan_change_backend, plan_change} =
      paused_with_backend(["\"members\"", "FOR UPDATE"], fn ->
        organization = Core.get_organization!(data.organization_id, authorize?: false)

        Core.update_organization_billing_plan(organization, %{billing_plan: :free}, authorize?: false)
      end)

    {deletion, deletion_backend} = block_deletion(data)
    assert_waiting_for(deletion_backend, plan_change_backend, "members")

    plan_change_result = resume(plan_change)
    deletion_result = Task.await(deletion, @timeout)

    assert :ok = deletion_result
    assert {:ok, {:ok, %Organization{billing_plan: :free}}} = plan_change_result
  end

  # The application path runs on its own connection; recording its backend lets the test
  # check that the deletion waits for it and not for something else.
  defp paused_with_backend(fragments, fun) do
    parent = self()

    task =
      paused(fragments, fn ->
        %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
        send(parent, {:application_backend, backend})
        fun.()
      end)

    assert_receive {:application_backend, backend}, @timeout
    {backend, task}
  end

  # The deletion runs on its own connection; recording its backend lets the test check
  # what it waits for.
  defp block_deletion(%{owner: owner, organization_id: organization_id}) do
    parent = self()

    task =
      blocked(fn ->
        %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
        send(parent, {:deletion_backend, backend})
        destroy_organization(owner, organization_id)
      end)

    assert_receive {:deletion_backend, backend}, @timeout
    {task, backend}
  end

  defp destroy_organization(owner, organization_id) do
    {result, _log} =
      with_log(fn ->
        organization = Core.get_organization!(organization_id, authorize?: false)

        Core.destroy_organization(organization, actor: with_session_claims(owner))
      end)

    result
  rescue
    error -> {:error, error}
  end

  # The deletion must wait for the application path (no other session blocks it), which
  # holds the row it locked in the table.
  defp assert_waiting_for(deletion_backend, application_backend, table) do
    %{rows: [[blocking]]} = Repo.query!("SELECT pg_blocking_pids($1)", [deletion_backend])

    assert blocking == [application_backend],
           "the deletion is blocked by #{inspect(blocking)}, not by the application path"

    # The application path is paused between statements, so it holds the row lock it
    # already took and nothing else.
    assert "idle in transaction" == activity_state(application_backend),
           "the application path is not paused: #{inspect(activity_state(application_backend))}"

    locks = row_locks(application_backend)

    assert locks[table] == "RowShareLock",
           "the application path locks #{inspect(locks)}, not #{inspect(table)} for update"
  end

  defp activity_state(backend) do
    %{rows: [[state]]} =
      Repo.query!("SELECT state FROM pg_stat_activity WHERE pid = $1", [backend])

    state
  end

  defp row_locks(backend) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT c.relname, l.mode
        FROM pg_locks l
        JOIN pg_class c ON c.oid = l.relation
        WHERE l.pid = $1 AND l.granted AND l.locktype = 'relation'
        """,
        [backend]
      )

    Map.new(rows, fn [name, mode] -> {name, mode} end)
  end

  defp assert_clean(result) do
    refute deadlock?(result), "the race deadlocked: #{inspect(result)}"
  end

  defp deadlock?({:ok, result}), do: deadlock?(result)
  defp deadlock?({:error, error}), do: deadlock?(error)
  defp deadlock?(%Postgrex.Error{postgres: %{code: :deadlock_detected}}), do: true
  defp deadlock?(%Ash.Error.Unknown.UnknownError{error: error}), do: deadlock?(error)
  defp deadlock?(%{errors: errors}) when is_list(errors), do: Enum.any?(errors, &deadlock?/1)
  defp deadlock?(error) when is_binary(error), do: String.contains?(error, "deadlock detected")
  defp deadlock?(_result), do: false

  # A path that finds the company gone while the deletion holds it fails cleanly.
  defp rejected?({:ok, {:error, error}}), do: ash_error?(error)
  defp rejected?(_result), do: false

  defp ash_error?(%{__struct__: module}) when is_atom(module),
    do: module |> to_string() |> String.starts_with?("Elixir.Ash.Error")

  defp ash_error?(_error), do: false

  defp committed_organization do
    data =
      independently(fn ->
        owner = admin_fixture(%{plan: :przedsiebiorca})
        %{owner: owner, organization_id: owner.member.organization_id}
      end)

    cleanup_on_exit(data)
    data
  end

  defp committed_transaction do
    data =
      independently(fn ->
        owner = admin_fixture(%{plan: :przedsiebiorca})
        organization_id = owner.member.organization_id

        %{
          owner: owner,
          organization_id: organization_id,
          transaction: seed_transaction!(organization_id, "TAGGED")
        }
      end)

    cleanup_on_exit(data)
    data
  end

  defp committed_sales_match do
    data =
      independently(fn ->
        owner = admin_fixture(%{plan: :przedsiebiorca})
        organization_id = owner.member.organization_id

        transaction = seed_transaction!(organization_id, "SALES")

        invoice =
          InvoicingFixtures.seed_sales_invoice!(
            %{
              invoice_number: "SI-#{System.unique_integer([:positive])}",
              buyer_full_name: "Acme Sp. z o.o.",
              seller_display_name: "Sprzedawca Sp. z o.o.",
              sale_date: ~D[2024-06-10],
              issue_date: ~D[2024-06-10],
              due_date: ~D[2024-06-24],
              payment_method: :transfer,
              currency: "PLN",
              buyer_type: :company,
              organization_id: organization_id
            },
            scope: scope_for(owner)
          )

        %{
          owner: owner,
          organization_id: organization_id,
          invoice: invoice,
          transaction: transaction
        }
      end)

    cleanup_on_exit(data)
    data
  end

  defp committed_cost_match do
    data =
      independently(fn ->
        owner = admin_fixture(%{plan: :przedsiebiorca})
        organization_id = owner.member.organization_id

        transaction = seed_transaction!(organization_id, "COST")
        invoice = seed_cost_invoice!(organization_id)

        %{
          owner: owner,
          organization_id: organization_id,
          invoice: invoice,
          transaction: transaction
        }
      end)

    cleanup_on_exit(data)
    data
  end

  defp committed_poland_draft do
    data =
      independently(fn ->
        owner = admin_fixture(%{plan: :przedsiebiorca})
        organization_id = owner.member.organization_id

        organization = Core.get_organization!(organization_id, authorize?: false)

        Ash.Seed.update!(organization, %{
          address: "ul. Testowa 1, 00-001 Warszawa",
          is_vat_payer: true,
          is_cash_account: false
        })

        InvoicingFixtures.connect_ksef!(organization_id)

        invoice =
          InvoicingFixtures.seed_sales_invoice!(
            %{
              invoice_type: :poland,
              currency: "PLN",
              sale_date: ~D[2026-01-10],
              issue_date: ~D[2026-01-10],
              due_date: ~D[2026-01-24],
              payment_method: :transfer,
              seller_nip: "1234567890",
              seller_display_name: "Acme Sp. z o.o.",
              seller_address: "ul. Testowa 1, 00-001 Warszawa",
              seller_account_number: "12345678901234567890123456",
              buyer_type: :company,
              buyer_id: "1111111111",
              buyer_full_name: "Acme Sp. z o.o.",
              buyer_address: "ul. Prosta 1, 00-001 Warszawa",
              buyer_country: "PL",
              ksef_invoice_kind: :vat,
              is_cash_account: true,
              organization_id: organization_id,
              sales_invoice_items: [
                %{
                  name: "Programming service",
                  quantity: Decimal.new("1"),
                  unit: "szt.",
                  unit_price: Decimal.new("100.00"),
                  vat_rate: "23"
                }
              ]
            },
            scope: scope_for(owner)
          )

        %{owner: owner, organization_id: organization_id, invoice: invoice}
      end)

    cleanup_on_exit(data)
    data
  end

  defp seed_transaction!(organization_id, kind) do
    unique = System.unique_integer([:positive])
    bank_account_id = bank_account_fixture_for_organization!(organization_id).id

    Ash.Seed.seed!(Transaction, %{
      transaction_id: "TX-#{kind}-#{unique}",
      internal_transaction_id: "INT-TX-#{kind}-#{unique}",
      creditor_name: "Acme Sp. z o.o.",
      creditor_account: "ACC123",
      debtor_name: "Sprzedawca Sp. z o.o.",
      debtor_account: "ACC456",
      amount: Money.new!("PLN", Decimal.new("100.00")),
      booking_date: ~D[2024-06-10],
      value_date: ~D[2024-06-10],
      remittance_information_unstructured: "Payment for a #{String.downcase(kind)} invoice",
      bank_account_id: bank_account_id,
      organization_id: organization_id
    })
  end

  defp seed_cost_invoice!(organization_id) do
    unique = System.unique_integer([:positive])

    blob =
      Ash.Seed.seed!(Blob, %{
        blob_path: "/test/path/cost_invoice_#{unique}.pdf",
        blob_checksum: "cost_invoice_checksum_#{unique}",
        original_filename: "cost_invoice_#{unique}.pdf",
        organization_id: organization_id
      })

    Ash.Seed.seed!(CostInvoice, %{
      seller: "Sprzedawca Sp. z o.o.",
      seller_display_name: "Sprzedawca Sp. z o.o.",
      invoice_identifier: "CI-#{unique}",
      description: "Test cost invoice",
      sale_date: ~D[2024-06-12],
      issue_date: ~D[2024-06-12],
      due_date: ~D[2024-06-26],
      amount: Money.new!("PLN", Decimal.new("-50.00")),
      skip_invoicing: false,
      organization_id: organization_id,
      blob_id: blob.id
    })
  end

  # The races write rows another connection can see, so they are removed after the test.
  # The deletion may have removed the company already.
  defp cleanup_on_exit(%{owner: owner, organization_id: organization_id}) do
    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        {_result, _log} =
          with_log(fn ->
            case Core.get_organization(organization_id,
                   authorize?: false,
                   not_found_error?: false
                 ) do
              {:ok, nil} ->
                :ok

              {:ok, organization} ->
                assert :ok =
                         Core.destroy_organization(organization,
                           actor: with_session_claims(owner)
                         )
            end

            if match?(
                 {:ok, %Firmowid.Core.User{}},
                 Core.get_user(owner.id, authorize?: false, not_found_error?: false)
               ) do
              assert :ok = Core.destroy_user(owner, actor: with_session_claims(owner))
            end
          end)
      end)
    end)
  end

  defp scope_for(user), do: %Scope{actor: user, tenant: user.member.organization_id}
end
