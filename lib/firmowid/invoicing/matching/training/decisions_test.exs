defmodule Firmowid.Invoicing.Matching.Training.DecisionsTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Core
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Invoicing.Matching.Training.Decisions
  alias Firmowid.Scope

  # A wrong label teaches the model to link a payment to an invoice it did not pay.
  test "learns from links and refusals, not from guesses and payments in parts" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = %Scope{actor: admin, tenant: organization_id}
    bank_account = bank_account_fixture!(admin)

    [paid, refused, in_parts, guessed] = for n <- 1..4, do: invoice!(organization_id, n)

    [payment, other, first_part, second_part, guess, other_part] =
      for n <- 1..6, do: payment!(bank_account, n)

    # Settled without an invoice long before the others were linked.
    skipped =
      payment!(bank_account, 7, %{skip_invoicing: true, updated_at: ~U[2026-01-13 10:00:00Z]})

    # A salary's transfer never pays an invoice, whenever it was assigned.
    salary =
      payment!(bank_account, 8, %{
        salary_month: ~D[2026-01-01],
        updated_at: ~U[2026-01-13 10:00:00Z]
      })

    connect =
      &Invoicing.connect_cost_invoice_transactions!(&1, Enum.map(&2, fn t -> t.id end), &3)

    connect.(guessed, [guess],
      scope: InvoiceMatching.matcher_scope(organization_id),
      context: %{ash_events_metadata: %{source: :history_reconciliation}}
    )

    # A guess stays one when a person adds the other part.
    connect.(guessed, [other_part], scope: scope)

    connect.(paid, [payment], scope: scope)
    connect.(in_parts, [first_part, second_part], scope: scope)
    Core.snooze_inbox_item!(Refusals.inbox_id(refused, other), nil, scope: scope)

    decisions = Map.new(Decisions.load(organization_id), &{&1.invoice_id, &1.pairs})

    assert Map.keys(decisions) -- [paid.id, refused.id] == []
    assert [%{transaction_id: id, match?: false}] = decisions[refused.id]
    assert id == other.id

    matches = Map.new(decisions[paid.id], &{&1.transaction_id, &1.match?})

    assert %{payment.id => true, other.id => false, salary.id => false} ==
             Map.take(matches, [payment.id, other.id, salary.id])

    refute is_map_key(matches, skipped.id)
    assert matches |> Map.values() |> Enum.count(& &1) == 1
  end

  # Matching meets such a pair when a payment comes before its invoice.
  test "judges the payment against the other invoices that waited for one" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    bank_account = bank_account_fixture!(admin)
    [paid, waiting] = for n <- 1..2, do: invoice!(organization_id, n)
    payment = payment!(bank_account, 1)

    Invoicing.connect_cost_invoice_transactions!(paid, [payment.id], scope: %Scope{actor: admin, tenant: organization_id})

    assert [%{wrong_pairs: [%{match?: false} = pair]}] = Decisions.load(organization_id)
    assert {pair.invoice_id, pair.transaction_id} == {waiting.id, payment.id}
  end

  defp invoice!(organization_id, number) do
    Ash.Seed.seed!(CostInvoice, %{
      seller: "Acme Sp. z o.o.",
      invoice_identifier: "FV/#{number}/2026",
      sale_date: ~D[2026-01-10],
      issue_date: ~D[2026-01-10],
      due_date: ~D[2026-01-24],
      amount: Money.new!("PLN", "-100.00"),
      organization_id: organization_id
    })
  end

  defp payment!(bank_account, number, attrs \\ %{}) do
    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          transaction_id: "TX-#{number}",
          internal_transaction_id: "INT-TX-#{number}",
          creditor_name: "Acme Sp. z o.o.",
          amount: Money.new!("PLN", "-100.00"),
          booking_date: ~D[2026-01-12],
          value_date: ~D[2026-01-12],
          bank_account_id: bank_account.id,
          organization_id: bank_account.organization_id
        },
        attrs
      )
    )
  end
end
