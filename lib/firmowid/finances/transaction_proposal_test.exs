defmodule Firmowid.Finances.TransactionProposalTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures

  alias Ash.Error.Invalid
  alias Firmowid.Blobs.Blob
  alias Firmowid.Core.Member
  alias Firmowid.Finances
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Payroll.UserSalary
  alias Firmowid.Scope
  alias Firmowid.Timetracker.HoursRecord
  alias Firmowid.Timetracker.Project
  alias Firmowid.Timetracker.Session

  @payout_account "PL27114020040000300201355387"

  setup do
    admin = admin_fixture()
    tenant = admin.member.organization_id
    accountant = user_fixture(%{role: :accountant, organization_id: tenant})

    %{
      tenant: tenant,
      member: admin.member,
      admin: Scope.new!(admin, tenant),
      accountant: Scope.new!(accountant, tenant),
      program: InvoiceMatching.matcher_scope(tenant),
      account: bank_account_fixture_for_organization!(tenant)
    }
  end

  test "applies many at once and undoes the batch, leaving every transfer as it was", context do
    %{admin: admin, member: member} = context
    salary!(member)
    invoice = cost_invoice!(context, "-500.00")

    proposals = [
      propose!(context, transfer!(context), :tax, :public_levy),
      propose!(context, transfer!(context), :own_transfer, :own_account),
      propose!(context, transfer!(context), :no_invoice, :payee_history),
      propose!(
        context,
        transfer!(context, %{amount: "-500.00"}),
        :connect_invoice,
        :invoice_match,
        %{
          cost_invoice_id: invoice.id
        }
      ),
      propose!(
        context,
        transfer!(context, %{amount: "-5000.00", creditor_account: @payout_account}),
        :salary,
        :payout_account
      )
    ]

    before = transfers(context)

    assert %{applied: 5, left_as_is: [], batch_id: batch_id} = apply_many!(proposals, admin)

    assert statuses(context, proposals) == [:skipped, :skipped, :skipped, :matched, :matched]
    assert [%{salary_month: ~D[2025-12-01]}] = Enum.filter(transfers(context), & &1.salary_month)
    assert listed(admin, %{state: :pending}) == []

    # The program judged a transfer before it was settled: its proposal does not replace the applied one.
    judged = Finances.get_transaction!(hd(proposals).transaction_id, scope: admin)

    assert_raise Invalid, fn ->
      propose!(context, judged, :no_invoice, :payee_history)
    end

    # Applying them again changes nothing.
    assert %{applied: 0, batch_id: nil, left_as_is: [_, _, _, _, _]} =
             apply_many!(proposals, admin)

    assert Finances.undo_transaction_proposal_batch!(batch_id, scope: admin) ==
             %{undone: 5, left_as_is: []}

    assert transfers(context) == before
    assert listed(admin, %{state: :pending}) == ids(proposals)
    assert %{undone: 0} = Finances.undo_transaction_proposal_batch!(batch_id, scope: admin)

    # Undoing is no answer, so the same proposals still hold, the invoice's too.
    assert %{applied: 5} = apply_many!(proposals, admin)
  end

  test "another answer takes nothing over from the one it replaces", context do
    invoice = cost_invoice!(context, "-30.00")
    transfer = transfer!(context)
    propose!(context, transfer, :connect_invoice, :invoice_match, %{cost_invoice_id: invoice.id})
    tax = propose!(context, transfer, :tax, :public_levy)

    assert tax.cost_invoice_id == nil
    assert %{applied: 1} = apply_many!([tax], context.accountant)
  end

  test "undoes only what the caller saw applied", context do
    %{accountant: accountant} = context
    proposal = propose!(context, transfer!(context), :tax, :public_levy)
    %{batch_id: first} = apply_many!([proposal], accountant)
    applied = Finances.get_transaction_proposal!(proposal.id, scope: accountant)
    assert {:error, _} = Finances.undo_transaction_proposal(proposal, scope: accountant)

    Finances.undo_transaction_proposal_batch!(first, scope: accountant)
    apply_many!([proposal], accountant)
    assert {:error, _} = Finances.undo_transaction_proposal(applied, scope: accountant)
    assert statuses(context, [proposal]) == [:skipped]
  end

  test "leaves alone a transfer settled since it was proposed or changed since it was applied",
       context do
    %{accountant: accountant, admin: admin} = context
    [settled, synced, restored, kept] = transfers = for _ <- 1..4, do: transfer!(context)

    [settled_id, synced_id, restored_id, _kept] =
      ids = transfers |> Enum.map(&propose!(context, &1, :no_invoice, :payee_history)) |> ids()

    connect!(context, cost_invoice!(context, "-30.00"), settled)
    Ash.Seed.update!(synced, %{creditor_name: "Zupełnie Inna Firma"})
    refute settled_id in listed(accountant, %{state: :pending})

    assert %{applied: 2, batch_id: batch_id, left_as_is: left} =
             Finances.apply_transaction_proposals!(ids, scope: accountant)

    assert Enum.sort(left) == Enum.sort([settled_id, synced_id])

    restored = Ash.reload!(restored, scope: admin)
    Finances.restore_transaction_for_matching!(restored, scope: admin)
    connect!(context, cost_invoice!(context, "-30.00"), restored)

    assert Finances.undo_transaction_proposal_batch!(batch_id, scope: accountant) ==
             %{undone: 1, left_as_is: [restored_id]}

    assert status(context, restored) == :matched
    assert status(context, kept) == :pending
  end

  test "a rejected answer stays away until the bank data changes", context do
    %{accountant: accountant} = context
    transfer = transfer!(context)
    propose = &propose!(context, &1, :no_invoice, :payee_history)

    first = propose.(transfer)
    assert propose.(transfer).id == first.id

    Finances.reject_transaction_proposal!(first, scope: accountant)
    assert %{applied: 0} = apply_many!([first], accountant)
    propose.(transfer)
    assert listed(accountant, %{state: :pending}) == []

    # Another answer may come, under an id of its own; rejecting it does not bring the first one back.
    other = propose!(context, transfer, :own_transfer, :own_account)
    assert listed(accountant, %{state: :pending}) == [other.id]
    assert other.id != first.id
    Finances.reject_transaction_proposal!(other, scope: accountant)
    propose.(transfer)
    assert listed(accountant, %{state: :pending}) == []

    renamed = Ash.Seed.update!(transfer, %{creditor_name: "Kawiarnia Inna"})
    again = propose.(renamed)
    assert listed(accountant, %{state: :pending}) == [again.id]
    assert status(context, transfer) == :pending
  end

  test "does not apply what took the place of the proposal the person saw", context do
    transfer = transfer!(context)
    seen = propose!(context, transfer, :no_invoice, :payee_history)
    propose!(context, transfer, :own_transfer, :own_account)

    assert %{applied: 0, left_as_is: [_seen]} = apply_many!([seen], context.accountant)

    assert {:error, _stale} =
             Finances.reject_transaction_proposal(seen, scope: context.accountant)

    assert status(context, transfer) == :pending
  end

  test "rejecting an invoice refuses the pair for the matching program, and a refused one is not linked",
       context do
    %{accountant: accountant, program: program} = context
    invoice = cost_invoice!(context, "-30.00")

    [rejected, refused] =
      for transfer <- [transfer!(context), transfer!(context)] do
        {transfer,
         propose!(context, transfer, :connect_invoice, :invoice_match, %{
           cost_invoice_id: invoice.id
         })}
      end

    {transfer, proposal} = rejected
    Finances.reject_transaction_proposal!(proposal, scope: accountant)
    assert [invoice] |> Refusals.load(program) |> Refusals.refused?(invoice, transfer)

    {transfer, proposal} = refused
    Firmowid.Invoicing.refuse_payment_match!(invoice.id, transfer.id, scope: accountant)
    assert %{applied: 0} = apply_many!([proposal], accountant)
    assert status(context, transfer) == :pending
  end

  test "links a salary only when the account and the amount tell which one", context do
    %{admin: admin, member: member} = context
    salary!(member)

    [refund, other_account] =
      for attributes <- [
            # A small repayment of costs to the employee's account.
            %{amount: "-120.00", creditor_account: @payout_account},
            %{amount: "-5000.00", creditor_account: "PL61109010140000071219812874"}
          ],
          do: propose!(context, transfer!(context, attributes), :salary, :payout_account)

    assert %{applied: 0, left_as_is: [_, _]} = apply_many!([refund, other_account], admin)
    assert statuses(context, [refund, other_account]) == [:pending, :pending]
  end

  test "only an administrator learns that a transfer is a payout", context do
    %{accountant: accountant, admin: admin} = context
    payout = propose!(context, transfer!(context), :salary, :payout_account)
    tax = propose!(context, transfer!(context), :tax, :public_levy)

    assert listed(admin, %{}) == ids([payout, tax])
    assert listed(accountant, %{}) == [tax.id]
    assert {:error, _} = Finances.reject_transaction_proposal(payout, scope: accountant)
    # Nor can another answer carry the reason.
    assert_raise Invalid, fn ->
      propose!(context, transfer!(context), :no_invoice, :payout_account)
    end

    # As with an id that never existed.
    unknown = Ash.UUIDv7.generate()

    assert %{applied: 0, left_as_is: [_, _]} =
             Finances.apply_transaction_proposals!([payout.id, unknown], scope: accountant)

    for role <- [:invoicing, :sales_invoicing, :employee] do
      scope =
        Scope.new!(user_fixture(%{role: role, organization_id: context.tenant}), context.tenant)

      assert listed(scope, %{}) == []
      assert {:error, _} = Finances.apply_transaction_proposals([tax.id], scope: scope)
      assert {:error, _} = Finances.reject_transaction_proposal(tax, scope: scope)
    end

    # The program proposes and never decides.
    assert {:error, _} = Finances.apply_transaction_proposals([tax.id], scope: context.program)

    assert {:error, _} =
             Finances.apply_transaction_proposal(tax, Ash.UUIDv7.generate(), scope: context.program)

    assert status(context, %{id: tax.transaction_id}) == :pending
  end

  test "another company neither sees nor changes them", context do
    proposal = propose!(context, transfer!(context), :tax, :public_levy)
    other = admin_fixture()
    other = Scope.new!(other, other.member.organization_id)

    assert listed(other, %{}) == []
    assert %{applied: 0} = apply_many!([proposal], other)
    assert {:error, _} = Finances.reject_transaction_proposal(proposal, scope: other)

    %{batch_id: batch_id} = apply_many!([proposal], context.admin)
    assert %{undone: 0} = Finances.undo_transaction_proposal_batch!(batch_id, scope: other)
    assert statuses(context, [proposal]) == [:skipped]

    foreign = %{context | program: InvoiceMatching.matcher_scope(other.tenant)}

    assert_raise Invalid, fn ->
      propose!(foreign, transfer!(context), :tax, :public_levy)
    end
  end

  defp propose!(%{program: program}, transfer, kind, reason, attributes \\ %{}) do
    Finances.propose_transaction_answer!(
      transfer,
      Map.merge(%{kind: kind, reason: reason}, attributes),
      scope: program
    )
  end

  defp apply_many!(proposals, scope), do: Finances.apply_transaction_proposals!(ids(proposals), scope: scope)

  defp listed(scope, filters), do: filters |> Finances.list_transaction_proposals!(scope: scope) |> ids()

  defp ids(proposals), do: proposals |> Enum.map(& &1.id) |> Enum.sort()

  defp statuses(context, proposals), do: Enum.map(proposals, &status(context, %{id: &1.transaction_id}))

  defp status(%{admin: admin}, %{id: id}) do
    Finances.get_transaction!(id, load: [:reconciliation_status], scope: admin).reconciliation_status
  end

  # Everything a transfer says of itself and of what it is linked to.
  defp transfers(%{admin: admin}) do
    for transfer <-
          Finances.list_transactions!(%{},
            query: [sort: [id: :asc]],
            load: [:reconciliation_status, :cost_invoices_join_assoc],
            scope: admin
          ) do
      Map.take(transfer, [
        :id,
        :skip_invoicing,
        :salary_member_id,
        :salary_user_id,
        :salary_month,
        :reconciliation_status,
        :cost_invoices_join_assoc
      ])
    end
  end

  defp connect!(%{admin: admin}, invoice, transfer),
    do: Firmowid.Invoicing.connect_cost_invoice_transactions!(invoice, [transfer.id], scope: admin)

  defp transfer!(%{account: account}, attributes \\ %{}) do
    {amount, attributes} = Map.pop(attributes, :amount, "-30.00")

    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          creditor_name: "Kawiarnia Wzór",
          amount: Money.new!(:PLN, amount),
          booking_date: ~D[2026-01-05],
          value_date: ~D[2026-01-05],
          skip_invoicing: false,
          bank_account_id: account.id,
          organization_id: account.organization_id
        },
        attributes
      )
    )
  end

  defp cost_invoice!(%{tenant: tenant}, amount) do
    Ash.Seed.seed!(CostInvoice, %{
      seller: "Acme Sp. z o.o.",
      invoice_identifier: "FV/#{System.unique_integer([:positive])}",
      sale_date: ~D[2026-01-02],
      issue_date: ~D[2026-01-02],
      due_date: ~D[2026-01-09],
      amount: Money.new!(:PLN, amount),
      organization_id: tenant
    })
  end

  # Ten hours for 500 PLN each, in December 2025.
  defp salary!(%Member{organization_id: tenant} = member) do
    Ash.Seed.update!(member, %{bank_account_number: @payout_account})
    project = Ash.Seed.seed!(Project, %{name: "Strona", organization_id: tenant})

    Ash.Seed.seed!(UserSalary, %{
      organization_id: tenant,
      member_id: member.id,
      hourly_rate: Decimal.new(500),
      starts_at: ~U[2025-01-01 00:00:00Z]
    })

    Ash.Seed.seed!(Session, %{
      organization_id: tenant,
      member_id: member.id,
      project_id: project.id,
      title: "Programowanie",
      start_datetime: ~U[2025-12-01 08:00:00Z],
      end_datetime: ~U[2025-12-01 18:00:00Z]
    })

    blob =
      Ash.Seed.seed!(Blob, %{
        organization_id: tenant,
        blob_path: "#{member.id}.pdf",
        blob_checksum: member.id,
        original_filename: "godziny.pdf"
      })

    Ash.Seed.seed!(HoursRecord, %{
      organization_id: tenant,
      member_id: member.id,
      blob_id: blob.id,
      month: 12,
      year: 2025,
      number_of_hours: 10,
      submission_status: :submitted
    })
  end
end
