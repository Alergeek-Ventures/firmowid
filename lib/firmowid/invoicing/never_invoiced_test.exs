defmodule Firmowid.Invoicing.NeverInvoicedTest do
  @moduledoc false
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Ash.Error.Changes.StaleRecord
  alias Ash.Error.Invalid
  alias Firmowid.Core
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.NeverInvoiced
  alias Firmowid.LocalDate
  alias Firmowid.Scope

  setup do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    %{
      scope: %Scope{actor: admin, tenant: organization_id},
      matcher: InvoiceMatching.matcher_scope(organization_id),
      bank_account: bank_account_fixture!(admin)
    }
  end

  # A skipped transfer counts as a cost, so Firmowid does it only as people did, until one objects.
  test "skips a payee's transfers after three answers, until a person restores one", context do
    [first, second, third, fourth, fifth] = for _ <- 1..5, do: transfer!(context, "Zen Parking")
    other = transfer!(context, "Acme Sp. z o.o.")

    for transfer <- [first, second] do
      Finances.skip_transaction_for_matching!(transfer, scope: context.scope)
    end

    refute NeverInvoiced.answered?(second, context.matcher)

    recent = transfer!(context, "Zen Parking", 0)
    old = transfer!(context, "Zen Parking", 61)
    Finances.skip_transaction_for_matching!(third, scope: context.scope)

    assert NeverInvoiced.answered?(third, context.matcher)

    assert status(context, [fourth, fifth, other, recent, old]) == [
             :skipped,
             :skipped,
             :pending,
             :pending,
             :pending
           ]

    fourth
    |> Ash.reload!(scope: context.scope)
    |> Finances.restore_transaction_for_matching!(scope: context.scope)

    next = transfer!(context, "ZEN PARKING")

    NeverInvoiced.skip(context.matcher)
    assert status(context, [fourth, next]) == [:pending, :pending]
  end

  test "keeps asking about a payee whose invoice exists", context do
    skip_three!(context, "MYJNIA BABELEK SP Z O O WARSZAWA")
    next = transfer!(context, "MYJNIA BABELEK SP Z O O WARSZAWA")

    cost_invoice!(context, "Myjnia Bąbelek Sp. z o.o.")

    NeverInvoiced.skip(context.matcher)
    assert status(context, [next]) == [:pending]
  end

  # A bank and an invoice often name one company differently, but share more than a common word.
  test "takes ten common characters for one payee, and no fewer", context do
    # "supermyjka" once the spaces are gone.
    skip_three!(context, "SUPERMYJKA BABELEK")
    cost_invoice!(context, "Super Myjka Serwis Sp. z o.o.")
    # "centralny" has nine.
    skip_three!(context, "Centralny Parking")
    cost_invoice!(context, "Centralny Ogród Sp. z o.o.")

    [similar, other] =
      for payee <- ["SUPERMYJKA BABELEK", "Centralny Parking"], do: transfer!(context, payee)

    NeverInvoiced.skip(context.matcher)
    assert status(context, [similar, other]) == [:pending, :skipped]
  end

  # Such a document shows that Firmowid guessed wrong, also about transfers skipped long ago.
  test "takes its own skips back once a document appears, and no person's", context do
    answered = skip_three!(context, "Zen Parking")
    [recent, old] = for days_ago <- [10, 90], do: transfer!(context, "Zen Parking", days_ago)
    NeverInvoiced.skip(context.matcher)
    Finances.auto_skip_transaction!(old, scope: context.matcher)
    # A person skips one more on a page opened before Firmowid did.
    seen = transfer!(context, "Zen Parking")
    Finances.auto_skip_transaction!(seen, scope: context.matcher)
    Finances.skip_transaction_for_matching!(seen, scope: context.scope)
    assert status(context, [recent, old, seen]) == [:skipped, :skipped, :skipped]

    assert {:error, %Invalid{errors: [%StaleRecord{}]}} =
             Finances.auto_restore_transaction(Ash.reload!(hd(answered), scope: context.scope),
               scope: context.matcher
             )

    cost_invoice!(context, "Zen Parking Sp. z o.o.")
    NeverInvoiced.skip(context.matcher)

    assert status(context, [recent, old]) == [:pending, :pending]
    assert status(context, [seen | answered]) == [:skipped, :skipped, :skipped, :skipped]

    restored = Ash.reload!(recent, scope: context.scope)
    refute restored.auto_skipped
    refute Finances.skip_transaction_for_matching!(restored, scope: context.scope).auto_skipped
  end

  # Skipping a payout or a transfer between own accounts would keep it from being assigned.
  test "learns nothing from transfers to the company itself", context do
    name = Core.get_organization!(context.scope.tenant, scope: context.scope).name
    skip_three!(context, name)
    next = transfer!(context, name)

    NeverInvoiced.skip(context.matcher)
    assert status(context, [next]) == [:pending]
  end

  defp skip_three!(context, payee) do
    for _ <- 1..3 do
      context |> transfer!(payee) |> Finances.skip_transaction_for_matching!(scope: context.scope)
    end
  end

  defp cost_invoice!(%{scope: scope}, seller) do
    Ash.Seed.seed!(CostInvoice, %{
      seller: seller,
      invoice_identifier: "FV/#{System.unique_integer([:positive])}",
      sale_date: ~D[2026-01-10],
      issue_date: ~D[2026-01-10],
      due_date: ~D[2026-01-24],
      amount: Money.new!("PLN", "-500.00"),
      organization_id: scope.tenant
    })
  end

  defp status(%{scope: scope}, transfers) do
    for transfer <- transfers,
        do: Ash.load!(transfer, [:reconciliation_status], scope: scope).reconciliation_status
  end

  defp transfer!(%{bank_account: bank_account}, payee, days_ago \\ 10) do
    id = Ash.UUID.generate()
    date = Date.add(LocalDate.today(), -days_ago)

    Ash.Seed.seed!(Transaction, %{
      transaction_id: id,
      internal_transaction_id: id,
      creditor_name: payee,
      amount: Money.new!("PLN", "-30.00"),
      booking_date: date,
      value_date: date,
      bank_account_id: bank_account.id,
      organization_id: bank_account.organization_id
    })
  end
end
