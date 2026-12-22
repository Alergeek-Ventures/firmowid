defmodule Firmowid.Assistant.ToolsTest do
  @moduledoc """
  The writes only the assistant offers: which roles get them, what each saves and what it refuses.
  """
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.AiTools
  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.Blobs
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceExpectedTransaction
  alias Firmowid.Scope

  @writes ~w(skip_transaction_for_matching create_expected_transaction update_expected_transaction
             delete_expected_transaction skip_cost_invoice restore_cost_invoice delete_cost_invoice
             skip_sales_invoice restore_sales_invoice delete_sales_invoice_draft create_sales_invoice_client_link
             revoke_sales_invoice_client_link)a
  @admin_writes [:delete_cost_invoice]
  @issuer_writes ~w(delete_sales_invoice_draft create_sales_invoice_client_link revoke_sales_invoice_client_link)a

  setup do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    organization_id = owner.member.organization_id
    accountant = user_in_org_fixture(organization_id, %{role: :accountant})

    %{owner: owner, scope: Scope.new!(accountant, organization_id)}
  end

  test "each role gets only the writes it may use, and each write asks for approval", %{
    owner: owner,
    scope: scope
  } do
    admin_tools = owner |> Scope.new!(scope.tenant) |> ToolPolicy.tools()

    for name <- @writes do
      assert ToolPolicy.approve(%{name: to_string(name)}, admin_tools) == :ask
    end

    accountant_names = scope |> ToolPolicy.tools() |> Enum.map(& &1.name)
    assert Enum.filter(@writes, &(&1 in accountant_names)) == @writes -- @admin_writes

    for {role, writes} <- [employee: [], invoicing: [], sales_invoicing: @issuer_writes] do
      member = user_in_org_fixture(scope.tenant, %{role: role})
      names = member |> Scope.new!(scope.tenant) |> ToolPolicy.tools() |> Enum.map(& &1.name)

      assert Enum.filter(@writes, &(&1 in names)) == writes,
             "#{role} sees other writes than it may use"
    end

    assert @writes -- (AiTools.mcp() ++ AiTools.api() ++ AiTools.script()) == @writes
  end

  test "skipping a transaction can be repeated, and a matched one is refused", %{
    owner: owner,
    scope: scope
  } do
    transaction = seed_transaction(owner)

    for _repeated <- 1..2 do
      assert {:ok, _result} =
               run(scope, :skip_transaction_for_matching, %{"id" => transaction.id})

      assert status(transaction, scope) == :skipped
    end

    matched = seed_transaction(owner)
    expected = seed_expected(scope)
    Finances.connect_expected_transaction_transactions!(expected, [matched.id], scope: scope)

    assert {:error, _reason} = run(scope, :skip_transaction_for_matching, %{"id" => matched.id})
    assert status(matched, scope) == :matched
    refute Finances.get_transaction!(matched.id, scope: scope).skip_invoicing
  end

  test "an expected transaction is added, changed and deleted", %{scope: scope} do
    input = %{
      "date" => "2026-11-20",
      "amount" => %{"amount" => "-1200.50", "currency" => "PLN"},
      "description" => "Czynsz"
    }

    assert {:ok, _result} = run(scope, :create_expected_transaction, %{"input" => input})
    assert [expected] = Finances.list_expected_transactions!(%{}, scope: scope)
    assert Money.equal?(expected.amount, Money.new!(:PLN, "-1200.50"))

    assert {:ok, _result} =
             run(scope, :update_expected_transaction, %{
               "id" => expected.id,
               "input" => %{"date" => "2026-11-25", "amount" => nil, "description" => nil}
             })

    changed = Finances.get_expected_transaction!(expected.id, scope: scope)
    assert changed.date == ~D[2026-11-25]
    assert changed.description == "Czynsz"
    assert Money.equal?(changed.amount, Money.new!(:PLN, "-1200.50"))

    assert {:ok, _result} = run(scope, :delete_expected_transaction, %{"id" => expected.id})
    assert [] == Finances.list_expected_transactions!(%{}, scope: scope)
  end

  test "expectations of the tax forecast, of a paid invoice and with a linked transfer are kept",
       %{
         owner: owner,
         scope: scope
       } do
    forecast = seed_expected(scope, %{forecast_key: "vat:2026-11"})
    paid = seed_expected(scope)

    invoice =
      Ash.Seed.seed!(SalesInvoice, %{
        organization_id: scope.tenant,
        seller_display_name: "Test Organization",
        issue_date: ~D[2026-11-01]
      })

    Ash.Seed.seed!(SalesInvoiceExpectedTransaction, %{
      organization_id: scope.tenant,
      sales_invoice_id: invoice.id,
      expected_transaction_id: paid.id
    })

    linked = seed_expected(scope)

    Finances.connect_expected_transaction_transactions!(linked, [seed_transaction(owner).id], scope: scope)

    for expected <- [forecast, paid] do
      assert {:error, _reason} =
               run(scope, :update_expected_transaction, %{
                 "id" => expected.id,
                 "input" => %{"date" => "2026-12-31"}
               })
    end

    for expected <- [forecast, paid, linked] do
      assert {:error, _reason} = run(scope, :delete_expected_transaction, %{"id" => expected.id})
      assert Finances.get_expected_transaction!(expected.id, scope: scope).date == expected.date
    end
  end

  test "skipping and restoring a cost invoice sets the state, and a matched one or a correction is refused",
       %{owner: owner, scope: scope} do
    invoice = seed_cost_invoice(scope, %{ksef_number: "KSEF-1"})

    for {name, status} <- [skip_cost_invoice: :skipped, restore_cost_invoice: :pending],
        _repeated <- 1..2 do
      assert {:ok, _result} = run(scope, name, %{"id" => invoice.id})
      assert cost_status(invoice, scope) == status
    end

    correction =
      seed_cost_invoice(scope, %{invoice_type: :kor, original_invoice_ksef_number: "KSEF-1"})

    assert {:error, _reason} = run(scope, :skip_cost_invoice, %{"id" => correction.id})

    Invoicing.connect_cost_invoice_transactions!(invoice, [seed_transaction(owner).id], scope: scope)

    assert {:error, _reason} = run(scope, :skip_cost_invoice, %{"id" => invoice.id})
    refute Invoicing.get_cost_invoice!(invoice.id, scope: scope).skip_invoicing
  end

  test "an administrator deletes a cost invoice from a file, but not one from KSeF", %{
    owner: owner,
    scope: scope
  } do
    admin = Scope.new!(owner, scope.tenant)
    {:ok, path} = Briefly.create(extname: ".pdf")
    File.write!(path, "%PDF-1.4 cost invoice")
    {:ok, blob} = Blobs.create_blob(path, "application/pdf", "faktura.pdf", scope: admin)
    uploaded = seed_cost_invoice(scope, %{blob_id: blob.id})
    imported = seed_cost_invoice(scope, %{ksef_number: "KSEF-1"})

    assert {:ok, _result} = run(admin, :delete_cost_invoice, %{"id" => uploaded.id})
    assert {:error, _reason} = run(admin, :delete_cost_invoice, %{"id" => imported.id})

    assert [%{id: id}] = Invoicing.list_cost_invoices!(%{}, scope: scope, page: false)
    assert id == imported.id
    assert {:ok, nil} = Blobs.get_blob(blob.id, scope: admin, not_found_error?: false)
  end

  test "skipping and restoring a sales invoice sets the state; a paid one, a draft and a correction are refused",
       %{owner: owner, scope: scope} do
    invoice = seed_sales_invoice(scope)

    for {name, status} <- [skip_sales_invoice: :skipped, restore_sales_invoice: :pending],
        _repeated <- 1..2 do
      assert {:ok, _result} = run(scope, name, %{"id" => invoice.id})
      assert sales_status(invoice, scope) == status
    end

    correction =
      seed_sales_invoice(scope, %{ksef_invoice_kind: :kor, corrected_invoice_id: invoice.id})

    draft = seed_sales_invoice(scope, %{invoice_number: nil})

    Invoicing.connect_sales_invoice_transactions!(invoice, [seed_transaction(owner).id], scope: scope)

    for refused <- [invoice, draft, correction] do
      assert {:error, _reason} = run(scope, :skip_sales_invoice, %{"id" => refused.id})
      refute Invoicing.get_sales_invoice!(refused.id, scope: scope).skip_invoicing
    end
  end

  test "someone who issues invoices deletes a draft, but not an issued invoice", %{scope: scope} do
    issuer = issuer_scope(scope)
    draft = seed_sales_invoice(scope, %{invoice_number: nil})
    issued = seed_sales_invoice(scope)

    assert {:ok, _result} = run(issuer, :delete_sales_invoice_draft, %{"id" => draft.id})

    # The accountant may delete an unsent invoice in the app, but the assistant deletes only drafts.
    for member <- [issuer, scope] do
      assert {:error, _reason} = run(member, :delete_sales_invoice_draft, %{"id" => issued.id})
    end

    assert [%{id: id}] = Invoicing.list_sales_invoices!(%{}, scope: scope, page: false)
    assert id == issued.id
  end

  test "a client link is shared with the corrections, stays out of reads and can be turned off",
       %{scope: scope} do
    issuer = issuer_scope(scope)
    invoice = seed_sales_invoice(scope)

    correction =
      seed_sales_invoice(scope, %{ksef_invoice_kind: :kor, corrected_invoice_id: invoice.id})

    draft = seed_sales_invoice(scope, %{invoice_number: nil})

    assert {:ok, result} =
             run(issuer, :create_sales_invoice_client_link, %{
               "input" => %{"invoice_id" => correction.id}
             })

    assert {:ok, ^result} =
             run(issuer, :create_sales_invoice_client_link, %{
               "input" => %{"invoice_id" => correction.id}
             })

    token = Invoicing.get_sales_invoice!(invoice.id, scope: scope).share_token
    assert result =~ "/faktura/#{token}"

    for {name, arguments} <- [
          get_sales_invoice: %{"id" => invoice.id},
          list_sales_invoices: %{}
        ] do
      assert {:ok, read} = run(scope, name, arguments)
      assert read =~ invoice.id
      refute read =~ token
    end

    for _repeated <- 1..2 do
      assert {:ok, _result} =
               run(issuer, :revoke_sales_invoice_client_link, %{
                 "input" => %{"invoice_id" => correction.id}
               })

      assert Invoicing.get_sales_invoice!(invoice.id, scope: scope).share_token == nil
    end

    assert {:error, _reason} =
             run(issuer, :create_sales_invoice_client_link, %{
               "input" => %{"invoice_id" => draft.id}
             })
  end

  test "another organization's records are out of reach", %{scope: scope} do
    other = admin_fixture(%{plan: :przedsiebiorca})
    other_scope = Scope.new!(other, other.member.organization_id)
    transaction = seed_transaction(other)
    expected = seed_expected(other_scope)

    assert {:error, _reason} =
             run(scope, :skip_transaction_for_matching, %{"id" => transaction.id})

    assert {:error, _reason} = run(scope, :delete_expected_transaction, %{"id" => expected.id})

    invoice = seed_cost_invoice(other_scope)
    assert {:error, _reason} = run(scope, :skip_cost_invoice, %{"id" => invoice.id})
    assert cost_status(invoice, other_scope) == :pending

    issued = seed_sales_invoice(other_scope)
    assert {:error, _reason} = run(scope, :skip_sales_invoice, %{"id" => issued.id})

    assert {:error, _reason} =
             run(scope, :create_sales_invoice_client_link, %{
               "input" => %{"invoice_id" => issued.id}
             })

    assert %{share_token: nil, skip_invoicing: false} =
             Invoicing.get_sales_invoice!(issued.id, scope: other_scope)

    assert status(transaction, other_scope) == :pending
    assert Finances.get_expected_transaction!(expected.id, scope: other_scope)
  end

  # Runs the tool as the assistant does once its card is approved.
  defp run(scope, name, arguments) do
    tool = Enum.find(ToolPolicy.tools(scope), &(&1.name == name))

    with {:ok, result, _raw} <-
           AshAi.Tools.execute(tool, arguments, %{actor: scope.actor, tenant: scope.tenant}),
         do: {:ok, result}
  end

  defp status(transaction, scope) do
    Finances.get_transaction!(transaction.id, scope: scope, load: [:reconciliation_status]).reconciliation_status
  end

  defp cost_status(invoice, scope) do
    Invoicing.get_cost_invoice!(invoice.id, scope: scope, load: [:reconciliation_status]).reconciliation_status
  end

  defp sales_status(invoice, scope) do
    Invoicing.get_sales_invoice!(invoice.id, scope: scope, load: [:reconciliation_status]).reconciliation_status
  end

  defp issuer_scope(scope), do: scope.tenant |> user_in_org_fixture(%{role: :sales_invoicing}) |> Scope.new!(scope.tenant)

  defp seed_sales_invoice(scope, attributes \\ %{}) do
    Ash.Seed.seed!(
      SalesInvoice,
      Map.merge(
        %{
          organization_id: scope.tenant,
          invoice_number: "FV/#{System.unique_integer([:positive])}",
          seller_display_name: "Test Organization",
          issue_date: ~D[2026-01-05],
          currency: "PLN"
        },
        attributes
      )
    )
  end

  defp seed_cost_invoice(scope, attributes \\ %{}) do
    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(
        %{
          organization_id: scope.tenant,
          invoice_identifier: "FV/1",
          issue_date: ~D[2026-01-05],
          due_date: ~D[2026-01-15],
          seller_display_name: "Acme Sp. z o.o.",
          amount: Money.new!(:PLN, -100)
        },
        attributes
      )
    )
  end

  defp seed_transaction(user) do
    Ash.Seed.seed!(Transaction, %{
      bank_account_id: bank_account_fixture!(user).id,
      organization_id: user.member.organization_id,
      amount: Money.new!(:PLN, -100),
      booking_date: ~D[2026-01-10],
      value_date: ~D[2026-01-10]
    })
  end

  defp seed_expected(scope, attributes \\ %{}) do
    Ash.Seed.seed!(
      ExpectedTransaction,
      Map.merge(
        %{
          organization_id: scope.tenant,
          date: ~D[2026-11-25],
          amount: Money.new!(:PLN, -100),
          description: "Oczekiwana płatność"
        },
        attributes
      )
    )
  end
end
