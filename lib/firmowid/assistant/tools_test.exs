defmodule Firmowid.Assistant.ToolsTest do
  @moduledoc """
  The writes only the assistant offers: which roles get them, what each saves and what it refuses.
  """
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.AiTools
  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceExpectedTransaction
  alias Firmowid.Scope

  @writes ~w(skip_transaction_for_matching create_expected_transaction update_expected_transaction
             delete_expected_transaction)a

  setup do
    owner = admin_fixture(%{plan: :przedsiebiorca})
    organization_id = owner.member.organization_id
    accountant = user_in_org_fixture(organization_id, %{role: :accountant})

    %{owner: owner, scope: Scope.new!(accountant, organization_id)}
  end

  test "accounting gets the writes and each asks for approval; roles below do not get them", %{
    scope: scope
  } do
    tools = ToolPolicy.tools(scope)

    for name <- @writes do
      assert ToolPolicy.approve(%{name: to_string(name)}, tools) == :ask
    end

    for role <- [:employee, :sales_invoicing, :invoicing] do
      member = user_in_org_fixture(scope.tenant, %{role: role})
      names = member |> Scope.new!(scope.tenant) |> ToolPolicy.tools() |> Enum.map(& &1.name)

      assert Enum.filter(@writes, &(&1 in names)) == [], "#{role} sees a write it may not use"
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

  test "another organization's records are out of reach", %{scope: scope} do
    other = admin_fixture(%{plan: :przedsiebiorca})
    other_scope = Scope.new!(other, other.member.organization_id)
    transaction = seed_transaction(other)
    expected = seed_expected(other_scope)

    assert {:error, _reason} =
             run(scope, :skip_transaction_for_matching, %{"id" => transaction.id})

    assert {:error, _reason} = run(scope, :delete_expected_transaction, %{"id" => expected.id})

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
