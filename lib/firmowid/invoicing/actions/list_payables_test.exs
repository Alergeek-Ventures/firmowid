defmodule Firmowid.Invoicing.Actions.ListPayablesTest do
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures

  alias Ash.Error.Forbidden
  alias Firmowid.Events.Event
  alias Firmowid.Finances.BankAccount
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CostInvoiceTransaction
  alias Firmowid.Scope

  @today ~D[2026-12-10]
  @known "PL61109010140000071219812874"
  @new "PL93102000030000777788889999"

  setup do
    org_id = admin_fixture().member.organization_id
    accountant = user_in_org_fixture(org_id, %{role: :accountant})
    %{org_id: org_id, scope: %Scope{actor: accountant, tenant: org_id}}
  end

  test "tells what to pay in the window, with the account, the title and what to check", %{
    org_id: org_id,
    scope: scope
  } do
    invoice!(org_id, "OLD/1", due: ~D[2026-09-01], account_number: @known)
    invoice!(org_id, "LATE/1", due: ~D[2026-12-08], account_number: @known)

    invoice!(org_id, "SOON/1",
      due: ~D[2026-12-17],
      account_number: @new,
      ksef_number: "KSEF-1",
      amount: "-200.50"
    )

    invoice!(org_id, "EUR/1",
      due: ~D[2026-12-12],
      amount: "-49",
      currency: :EUR,
      account_number: nil
    )

    invoice!(org_id, "NEXT/1", due: ~D[2026-12-18])
    invoice!(admin_fixture().member.organization_id, "OTHER/1", due: ~D[2026-12-12])
    paid = invoice!(org_id, "PAID/1", due: ~D[2026-12-12])

    pay!(scope, paid)

    result = payables(scope)

    assert [late, eur, soon] = result.payables
    assert %{title: "LATE/1", unconfirmed: true, due_date: ~D[2026-12-08]} = late
    assert late.account == String.trim_leading(@known, "PL")
    assert %{title: "EUR/1", unconfirmed: false, account: nil} = eur

    assert %{title: "KSEF-1, SOON/1", unconfirmed: false} = soon
    assert :account_changed in soon.warnings
    assert soon.previous_account == String.trim_leading(@known, "PL")
    assert Money.equal?(soon.amount, Money.new!(:PLN, "200.50"))

    assert Enum.sort(Enum.map(result.totals, &Money.to_string!/1)) ==
             Enum.sort(Enum.map([Money.new!(:PLN, "300.50"), Money.new!(:EUR, "49")], &Money.to_string!/1))

    assert result.older_unconfirmed_count == 1

    # An accountant may not read the synchronizations, but has to know how far the bank tells.
    assert %{bank_connected: true, bank_fetched_on: ~D[2026-12-09]} = result
  end

  test "warns about the account also when split payment or another currency keeps the invoice out of a bank file",
       %{
         org_id: org_id,
         scope: scope
       } do
    invoice!(org_id, "1", due: ~D[2026-12-11], split_payment: true, account_number: nil)

    invoice!(org_id, "2",
      due: ~D[2026-12-12],
      currency: :EUR,
      account_number: "PL00000000000000000000000000"
    )

    invoice!(org_id, "3",
      due: ~D[2026-12-13],
      currency: :EUR,
      account_number: "DE89370400440532013000",
      account_swift: "COBADEFFXXX",
      seller_nip: "1111111111"
    )

    # An American account is no IBAN and has no checksum to be wrong.
    invoice!(org_id, "4",
      due: ~D[2026-12-14],
      currency: :USD,
      account_number: "123456789012",
      seller_nip: "4444444444"
    )

    assert [split, invalid, foreign, american] = payables(scope).payables
    assert split.warnings == [:compare_with_document, :split_payment, :no_account]
    assert invalid.warnings == [:compare_with_document, :invalid_account]
    assert %{warnings: [:compare_with_document], account_swift: "COBADEFFXXX"} = foreign
    assert american.warnings == [:compare_with_document]
  end

  test "takes off what was paid before the issue, and names a factor's account", %{
    org_id: org_id,
    scope: scope
  } do
    invoice!(org_id, "PAID", due: ~D[2026-12-11], paid_before_issue: Decimal.new("100"))

    invoice!(org_id, "PART",
      due: ~D[2026-12-12],
      paid_before_issue: Decimal.new("40"),
      account_is_factors: true
    )

    # Paid in full, then corrected up: only the change is left.
    invoice!(org_id, "MORE",
      due: ~D[2026-12-13],
      paid_before_issue: Decimal.new("100"),
      ksef_number: "KSEF-1"
    )

    invoice!(
      org_id,
      "COR",
      [due: ~D[2026-12-13], amount: "-23", paid_before_issue: Decimal.new(0)] ++
        correction("KSEF-1")
    )

    # The latest correction says whose the account is.
    invoice!(
      org_id,
      "COR/2",
      [
        due: ~D[2026-12-13],
        amount: "-1",
        paid_before_issue: Decimal.new(0),
        account_is_factors: true
      ] ++
        correction("KSEF-1", ~N[2026-12-06 10:00:00])
    )

    assert [part, more] = payables(scope).payables
    assert Money.equal?(part.amount, Money.new!(:PLN, "60"))
    assert part.warnings == [:compare_with_document, :partly_paid, :factor_account]
    assert Money.equal?(more.amount, Money.new!(:PLN, "24"))
    assert :factor_account in more.warnings
  end

  test "leaves out an invoice whose correction is paid, and minds split payment told by a correction",
       %{
         org_id: org_id,
         scope: scope
       } do
    invoice!(org_id, "1", due: ~D[2026-12-11], ksef_number: "KSEF-1")
    paid = invoice!(org_id, "1-COR", [due: ~D[2026-12-11], amount: "-1"] ++ correction("KSEF-1"))

    # Such a link is older than the rule that a transfer pays the corrected invoice.
    Ash.Seed.seed!(CostInvoiceTransaction, %{
      organization_id: org_id,
      cost_invoice_id: paid.id,
      transaction_id: transfer!(scope).id
    })

    invoice!(org_id, "2", due: ~D[2026-12-12], ksef_number: "KSEF-2")

    invoice!(
      org_id,
      "2-COR",
      [due: ~D[2026-12-12], amount: "-1", split_payment: true] ++ correction("KSEF-2")
    )

    assert [%{title: "KSEF-2, 2", warnings: [:split_payment]}] = payables(scope).payables
  end

  test "tells an invoice added twice once, and that its other copy is already paid", %{
    org_id: org_id,
    scope: scope
  } do
    invoice!(org_id, "fv 1/2026", due: ~D[2026-12-12])
    invoice!(org_id, "FV1/2026", due: ~D[2026-12-12], ksef_number: "KSEF-1")
    pay!(scope, invoice!(org_id, "FV 2/2026", due: ~D[2026-12-13]))
    invoice!(org_id, "FV 2/2026", due: ~D[2026-12-13], ksef_number: "KSEF-2")
    # Skipping one copy leaves the other to be paid.
    invoice!(org_id, "FV 3/2026", due: ~D[2026-12-13], skip_invoicing: true)
    invoice!(org_id, "FV 3/2026", due: ~D[2026-12-13], ksef_number: "KSEF-3")
    # The seller of the first says it was paid before it was issued.
    invoice!(org_id, "FV 4/2026", due: ~D[2026-12-13], paid_before_issue: Decimal.new("100"))
    invoice!(org_id, "FV 4/2026", due: ~D[2026-12-13], ksef_number: "KSEF-4")

    # The rest of the first was settled elsewhere.
    part_paid = invoice!(org_id, "FV 7/2026", due: ~D[2026-12-17], skip_invoicing: true)
    pay!(scope, part_paid, "-60")
    invoice!(org_id, "FV 7/2026", due: ~D[2026-12-17], ksef_number: "KSEF-7")

    # A copy that waits for the check of the history is not listed, so it does not hide the other one.
    imported =
      invoice!(org_id, "FV 8/2026",
        due: ~D[2026-12-17],
        ksef_number: "KSEF-8",
        awaiting_history_reconciliation: true
      )

    pay!(scope, imported, "-60")
    invoice!(org_id, "FV 8/2026", due: ~D[2026-12-17], amount: "-3")

    # The file gives what is left after the part KSeF tells about.
    invoice!(org_id, "FV 6/2026",
      due: ~D[2026-12-16],
      amount: "-40",
      paid_before_issue: Decimal.new(0)
    )

    invoice!(org_id, "FV 6/2026",
      due: ~D[2026-12-16],
      paid_before_issue: Decimal.new(60),
      ksef_number: "KSEF-6"
    )

    # Its transfers went to both copies.
    pay!(scope, invoice!(org_id, "FV 9/2026", due: ~D[2026-12-17]), "-60")
    pay!(scope, invoice!(org_id, "FV 9/2026", due: ~D[2026-12-17], ksef_number: "KSEF-9"), "-40")

    # The same number of another seller, or of another month for the same amount, is another invoice.
    invoice!(org_id, "FV1/2026", due: ~D[2026-12-14], amount: "-7", seller_nip: "1111111111")
    pay!(scope, invoice!(org_id, "FV/5", due: ~D[2026-12-04]))
    invoice!(org_id, "FV/5", due: ~D[2026-12-15], ksef_number: "KSEF-5")

    result = payables(scope)

    assert [
             %{title: "KSEF-1, FV1/2026", warnings: [:added_twice]},
             %{title: "KSEF-2, FV 2/2026", warnings: [:other_copy_paid]},
             %{title: "KSEF-3, FV 3/2026", warnings: []},
             %{title: "KSEF-4, FV 4/2026", warnings: [:other_copy_paid]},
             %{title: "FV1/2026", warnings: [:compare_with_document]},
             %{title: "KSEF-5, FV/5", warnings: []},
             %{title: "KSEF-6, FV 6/2026", warnings: [:added_twice, :partly_paid]},
             %{title: "KSEF-7, FV 7/2026", warnings: [:other_copy_paid]},
             %{title: "FV 8/2026"},
             %{title: "FV 9/2026", warnings: [_, :other_copy_paid]},
             %{title: "KSEF-9, FV 9/2026", warnings: [:other_copy_paid]}
           ] = result.payables

    assert [total] = result.totals
    assert Money.equal?(total, Money.new!(:PLN, "350"))
  end

  test "counts a correction added as a file once, and says when split payment is not known for one",
       %{
         org_id: org_id,
         scope: scope
       } do
    invoice!(org_id, "FV", due: @today, ksef_number: "KSEF-1")

    invoice!(
      org_id,
      "COR",
      [due: @today, amount: "-20", split_payment: nil] ++ correction("KSEF-1")
    )

    invoice!(org_id, "COR", due: @today, amount: "-20")

    # Both copies say it was paid, and then a correction adds to it.
    invoice!(org_id, "PAID", due: @today, paid_before_issue: Decimal.new(100))

    invoice!(org_id, "PAID",
      due: @today,
      paid_before_issue: Decimal.new(100),
      ksef_number: "KSEF-2"
    )

    invoice!(org_id, "PAID/COR", [due: @today, amount: "-30"] ++ correction("KSEF-2"))

    result = payables(scope)
    payable = Enum.find(result.payables, &(&1.title == "KSEF-1, FV"))
    assert Money.equal?(payable.amount, Money.new!(:PLN, "120"))
    assert payable.warnings == [:compare_with_document]
    assert [total] = result.totals
    assert Money.equal?(total, Money.new!(:PLN, "150"))
  end

  test "an old account in a currency of no invoice does not age the bank data", %{
    org_id: org_id,
    scope: scope
  } do
    seed_account(org_id, ~U[2026-12-09 12:00:00Z])
    seed_account(org_id, ~U[2026-11-02 12:00:00Z], "EUR")
    invoice!(org_id, "FV", due: @today)

    assert %{bank_fetched_on: ~D[2026-12-09]} = payables(scope)

    invoice!(org_id, "EUR/1", due: @today, currency: :EUR)
    assert %{bank_fetched_on: ~D[2026-11-02]} = payables(scope)
  end

  test "says that no bank is connected, and is closed to those who may not read cost invoices", %{
    org_id: org_id,
    scope: scope
  } do
    assert %{bank_connected: false, bank_fetched_on: nil, payables: [], totals: []} =
             payables(scope)

    for role <- [:employee, :sales_invoicing] do
      member = user_in_org_fixture(org_id, %{role: role})

      assert {:error, %Forbidden{}} =
               Invoicing.list_payables(%{}, scope: %Scope{actor: member, tenant: org_id})
    end
  end

  defp payables(scope), do: Invoicing.list_payables!(%{}, scope: scope, private_arguments: %{today: @today})

  defp correction(ksef_number, stored_at \\ ~N[2026-12-05 10:00:00]),
    do: [original_invoice_ksef_number: ksef_number, ksef_permanent_storage_date: stored_at]

  defp pay!(scope, invoice, amount \\ "-100"),
    do: Invoicing.connect_cost_invoice_transactions!(invoice, [transfer!(scope, amount).id], scope: scope)

  defp transfer!(scope, amount \\ "-100") do
    Ash.Seed.seed!(Transaction, %{
      organization_id: scope.tenant,
      bank_account_id: seed_account(scope.tenant, ~U[2026-12-09 12:00:00Z]).id,
      amount: Money.new!(:PLN, amount),
      booking_date: @today,
      value_date: @today
    })
  end

  defp invoice!(org_id, number, attrs) do
    {due, attrs} = Keyword.pop!(attrs, :due)
    {amount, attrs} = Keyword.pop(attrs, :amount, "-100")
    {currency, attrs} = Keyword.pop(attrs, :currency, :PLN)

    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(
        %{
          organization_id: org_id,
          invoice_identifier: number,
          issue_date: Date.add(due, -14),
          due_date: due,
          seller: "Acme Sp. z o.o.",
          seller_nip: "1234563218",
          account_number: @known,
          split_payment: false,
          amount: Money.new!(currency, amount)
        },
        Map.new(attrs)
      )
    )
  end

  defp seed_account(org_id, synced_at, currency \\ "PLN") do
    account =
      Ash.Seed.seed!(BankAccount, %{
        organization_id: org_id,
        gocardless_id: Ash.UUID.generate(),
        name: "Rachunek firmowy",
        iban: "PL#{System.unique_integer([:positive])}",
        currency: currency
      })

    Ash.Seed.seed!(Event, %{
      organization_id: org_id,
      record_id: account.id,
      resource: BankAccount,
      action: :sync_from_gocardless,
      action_type: :update,
      occurred_at: synced_at,
      data: %{},
      metadata: %{}
    })

    account
  end
end
