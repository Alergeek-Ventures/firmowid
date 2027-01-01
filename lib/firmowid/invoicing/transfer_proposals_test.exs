defmodule Firmowid.Invoicing.TransferProposalsTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.TransferProposals
  alias Firmowid.Scope

  @payout_account "PL27114020040000300201355387"
  @zus_account "83600000020260000000000000"

  setup do
    company!()
  end

  test "proposes what each rule tells, for administrators the payout too, and changes nothing when run again",
       context do
    %{admin: admin} = context
    Ash.Seed.update!(context.member, %{bank_account_number: @payout_account})
    other = company!()
    transfer!(other, "ZUS", %{creditor_account: @zus_account})

    invoice = cost_invoice!(context, "Acme Sp. z o.o.")
    paid = transfer!(context, "Acme Sp. z o.o.", %{title: "FV 7/2026", amount: "-123.45"})
    zus = transfer!(context, "ZUS", %{creditor_account: @zus_account})
    own = transfer!(context, context.company)
    payout = transfer!(context, "Jan Kowalski", %{creditor_account: @payout_account})
    skip_three!(context, "Parking Wzór")
    parking = transfer!(context, "PARKING WZOR")
    transfer!(context, "Nieznany Sklep")

    TransferProposals.refresh(context.program)

    assert proposed(admin) ==
             %{
               paid.id => {:connect_invoice, :invoice_match, invoice.id},
               zus.id => {:tax, :public_levy, nil},
               own.id => {:own_transfer, :own_account, nil},
               payout.id => {:salary, :payout_account, nil},
               parking.id => {:no_invoice, :payee_history, nil}
             }

    accountant = user_fixture(%{role: :accountant, organization_id: admin.tenant})
    refute payout.id in Map.keys(proposed(Scope.new!(accountant, admin.tenant)))
    assert proposed(other.admin) == %{}

    # Nobody answered anything by this.
    assert Enum.all?([paid, zus, own, payout, parking], &(status(context, &1) == :pending))

    rows = Finances.list_transaction_proposals!(%{}, scope: admin)
    TransferProposals.refresh(context.program)
    assert Finances.list_transaction_proposals!(%{}, scope: admin) == rows
  end

  test "a batch applied and undone is proposed as before, and a rejected answer stays away",
       context do
    %{admin: admin, program: program} = context

    [first, second] =
      for _ <- 1..2, do: transfer!(context, "ZUS", %{creditor_account: @zus_account})

    TransferProposals.refresh(program)
    ids = Enum.map(Finances.list_transaction_proposals!(%{}, scope: admin), & &1.id)

    %{applied: 2, batch_id: batch_id} = Finances.apply_transaction_proposals!(ids, scope: admin)
    TransferProposals.refresh(program)
    assert proposed(admin) == %{}

    Finances.undo_transaction_proposal_batch!(batch_id, scope: admin)
    TransferProposals.refresh(program)
    assert admin |> proposed() |> Map.keys() |> Enum.sort() == Enum.sort([first.id, second.id])
    assert status(context, first) == :pending

    %{state: :pending}
    |> Finances.list_transaction_proposals!(scope: admin)
    |> Enum.find(&(&1.transaction_id == first.id))
    |> Finances.reject_transaction_proposal!(scope: admin)

    TransferProposals.refresh(program)
    assert Map.keys(proposed(admin)) == [second.id]
  end

  test "proposes no invoice only for a payee skipped three times that has no document", context do
    %{admin: admin, program: program} = context
    # Twice only.
    [restored | _] = skip_three!(context, "Kiosk Wzór")
    Finances.restore_transaction_for_matching!(restored, scope: admin)
    # A bank and an invoice often name one company differently.
    skip_three!(context, "MYJNIA BABELEK SP Z O O WARSZAWA")
    transfer!(context, "MYJNIA BABELEK SP Z O O WARSZAWA")
    cost_invoice!(context, "Myjnia Bąbelek Sp. z o.o.")

    skip_three!(context, "Parking Wzór")
    parking = transfer!(context, "Parking Wzór")
    TransferProposals.refresh(program)
    assert Map.keys(proposed(admin)) == [parking.id]

    # The invoice that came takes the proposal back, and without it the proposal returns.
    invoice = cost_invoice!(context, "Parking Wzór Sp. z o.o.")
    TransferProposals.refresh(program)
    assert proposed(admin) == %{}

    Ash.Seed.update!(invoice, %{seller: "Inna Firma"})
    TransferProposals.refresh(program)
    assert Map.keys(proposed(admin)) == [parking.id]
  end

  test "an expected payment tells, as an invoice does, that a payee has documents", context do
    %{admin: admin, program: program} = context

    for payee <- ["Leasing Wzór", "Foto Lux", "Kiosk Wzór"] do
      skip_three!(context, payee)
      transfer!(context, payee)
    end

    expect =
      &Finances.create_manual_expected_transaction!(Map.put(&1, :date, ~D[2026-11-05]),
        scope: admin
      )

    expect.(%{description: "Leasing Wzór", amount: Money.new!(:PLN, "-60.00")})

    expect.(%{
      description: "Zdjęcia",
      counterparty_name: "Fotolux",
      amount: Money.new!(:PLN, "-60.00")
    })

    TransferProposals.refresh(program)
    assert [{:no_invoice, :payee_history, nil}] = Map.values(proposed(admin))
  end

  test "takes back what no longer holds also while the transfer is settled, and no payout in euros",
       context do
    %{admin: admin, program: program} = context
    Ash.Seed.update!(context.member, %{bank_account_number: @payout_account})
    payout = transfer!(context, "Jan Kowalski", %{creditor_account: @payout_account})
    euros = transfer!(context, "Jan Kowalski", %{creditor_account: @payout_account})
    Ash.Seed.update!(euros, %{amount: Money.new!(:EUR, "-30.00")})
    TransferProposals.refresh(program)
    assert Map.keys(proposed(admin)) == [payout.id]

    skipped = Finances.skip_transaction_for_matching!(payout, scope: admin)
    Ash.Seed.update!(context.member, %{bank_account_number: nil})
    TransferProposals.refresh(program)
    Finances.restore_transaction_for_matching!(skipped, scope: admin)
    assert proposed(admin) == %{}
  end

  defp company! do
    admin = admin_fixture()
    tenant = admin.member.organization_id
    scope = Scope.new!(admin, tenant)

    %{
      admin: scope,
      member: admin.member,
      company: Firmowid.Core.get_organization!(tenant, scope: scope).name,
      program: InvoiceMatching.matcher_scope(tenant),
      account: bank_account_fixture_for_organization!(tenant)
    }
  end

  defp proposed(scope) do
    %{state: :pending}
    |> Finances.list_transaction_proposals!(scope: scope)
    |> Map.new(&{&1.transaction_id, {&1.kind, &1.reason, &1.cost_invoice_id}})
  end

  defp status(%{admin: admin}, %{id: id}),
    do: Finances.get_transaction!(id, load: [:reconciliation_status], scope: admin).reconciliation_status

  defp skip_three!(%{admin: admin} = context, payee) do
    for _ <- 1..3,
        do: context |> transfer!(payee) |> Finances.skip_transaction_for_matching!(scope: admin)
  end

  defp transfer!(%{account: account}, payee, attributes \\ %{}) do
    Ash.Seed.seed!(Transaction, %{
      creditor_name: payee,
      creditor_account: attributes[:creditor_account],
      remittance_information_unstructured: attributes[:title],
      amount: Money.new!(:PLN, attributes[:amount] || "-30.00"),
      booking_date: ~D[2026-11-05],
      value_date: ~D[2026-11-05],
      skip_invoicing: false,
      bank_account_id: account.id,
      organization_id: account.organization_id
    })
  end

  defp cost_invoice!(%{admin: %{tenant: tenant}}, seller) do
    Ash.Seed.seed!(CostInvoice, %{
      seller: seller,
      invoice_identifier: "FV 7/2026",
      sale_date: ~D[2026-11-02],
      issue_date: ~D[2026-11-02],
      due_date: ~D[2026-11-09],
      amount: Money.new!(:PLN, "-123.45"),
      organization_id: tenant
    })
  end
end
