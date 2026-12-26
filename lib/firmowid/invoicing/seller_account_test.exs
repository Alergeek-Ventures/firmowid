defmodule Firmowid.Invoicing.SellerAccountTest do
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SellerAccount
  alias Firmowid.Scope

  @known "61109010140000071219812874"
  @new "50102013300000210201234567"

  setup do
    admin = admin_fixture()
    %{scope: %Scope{actor: admin, tenant: admin.member.organization_id}}
  end

  describe "the next invoice with a new account" do
    setup %{scope: scope} do
      invoice!(scope, ~D[2026-01-10], "PL" <> @known)
      %{first: invoice!(scope, ~D[2026-02-10], @new)}
    end

    test "is still announced while the first one waits for its payment", %{
      scope: scope,
      first: first
    } do
      next = invoice!(scope, ~D[2026-02-20], "PL50 1020 1330 0000 2102 0123 4567")
      last_day = invoice!(scope, ~D[2026-04-11], @new)

      expected = %{account: @new, previous_account: @known, previous_on: ~D[2026-01-10]}

      assert SellerAccount.changes([first, next, last_day], scope) == %{
               first.id => Map.put(expected, :unpaid_since, nil),
               next.id => Map.put(expected, :unpaid_since, ~D[2026-02-10]),
               last_day.id => Map.put(expected, :unpaid_since, ~D[2026-02-10])
             }
    end

    test "is not announced after 60 days", %{scope: scope} do
      assert SellerAccount.changes([invoice!(scope, ~D[2026-04-12], @new)], scope) == %{}
    end

    test "is not announced once an earlier one is paid", %{scope: scope} do
      second = invoice!(scope, ~D[2026-02-15], @new)
      next = invoice!(scope, ~D[2026-02-20], @new)
      assert Map.has_key?(SellerAccount.changes([next], scope), next.id)

      Invoicing.connect_cost_invoice_transactions!(second, [transaction!(scope).id], scope: scope)

      assert SellerAccount.changes([next], scope) == %{}
    end

    test "is not announced once an earlier one is settled outside Firmowid", %{
      scope: scope,
      first: first
    } do
      Invoicing.toggle_cost_invoice_skip!(first, scope: scope)

      assert SellerAccount.changes([invoice!(scope, ~D[2026-02-20], @new)], scope) == %{}
    end
  end

  test "an account from a correction is settled with the invoice it corrects", %{scope: scope} do
    original =
      invoice!(scope, ~D[2026-01-10], @known, ksef_number: "1234563218-20260110-AAAAAA-01")

    invoice!(scope, ~D[2026-02-10], @new, original_invoice_ksef_number: original.ksef_number)
    next = invoice!(scope, ~D[2026-02-20], @new)
    assert Map.has_key?(SellerAccount.changes([next], scope), next.id)

    Invoicing.connect_cost_invoice_transactions!(original, [transaction!(scope).id], scope: scope)

    assert SellerAccount.changes([next], scope) == %{}
  end

  test "a correction with another account is announced when the seller has no earlier invoice", %{
    scope: scope
  } do
    number = "1234563218-20260110-AAAAAA-01"
    original = invoice!(scope, ~D[2026-01-10], @known, ksef_number: number)

    correction = [
      original_invoice_ksef_number: number,
      ksef_permanent_storage_date: ~U[2026-01-12 10:00:00Z]
    ]

    invoice!(scope, ~D[2026-01-12], @new, correction)

    original =
      Ash.load!(original, [:effective_seller_nip, :effective_account_number], scope: scope)

    assert SellerAccount.changes([original], scope) == %{
             original.id => %{
               account: @new,
               previous_account: @known,
               previous_on: ~D[2026-01-10],
               unpaid_since: nil
             }
           }
  end

  test "each seller is compared with their own invoices only", %{scope: scope} do
    invoice!(scope, ~D[2026-01-10], @known)
    invoice!(scope, ~D[2026-01-10], @new, seller_nip: "5260250274")

    changed = invoice!(scope, ~D[2026-02-10], @new)
    unchanged = invoice!(scope, ~D[2026-02-10], @new, seller_nip: "526-025-02-74")
    first = invoice!(scope, ~D[2026-02-10], @new, seller_nip: "9876543210")

    assert [changed, unchanged, first] |> SellerAccount.changes(scope) |> Map.keys() == [
             changed.id
           ]
  end

  defp invoice!(scope, issue_date, account_number, overrides \\ []) do
    attributes = %{
      organization_id: scope.tenant,
      seller: "Acme Sp. z o.o.",
      seller_nip: "1234563218",
      invoice_identifier: "FV/#{System.unique_integer([:positive])}",
      sale_date: issue_date,
      issue_date: issue_date,
      amount: Money.new!(:PLN, "-100.00"),
      account_number: account_number,
      skip_invoicing: false
    }

    CostInvoice
    |> Ash.Seed.seed!(Enum.into(overrides, attributes))
    |> Ash.load!([:effective_seller_nip, :effective_account_number], scope: scope)
  end

  defp transaction!(scope) do
    Ash.Seed.seed!(Transaction, %{
      bank_account_id: bank_account_fixture_for_organization!(scope.tenant).id,
      organization_id: scope.tenant,
      amount: Money.new!(:PLN, "-100.00"),
      creditor_name: "Acme Sp. z o.o.",
      booking_date: ~D[2026-02-16],
      value_date: ~D[2026-02-16]
    })
  end
end
