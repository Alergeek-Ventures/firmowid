defmodule Firmowid.Assistant.ToolsTest do
  @moduledoc """
  The writes only the assistant offers: which roles get them, what each saves and what it refuses.
  """
  use Firmowid.DataCase

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.Test.Support.SalesInvoiceEmailTestHelpers

  alias Firmowid.AiTools
  alias Firmowid.Assistant.Operations
  alias Firmowid.Assistant.ToolPolicy
  alias Firmowid.Blobs
  alias Firmowid.Core
  alias Firmowid.Delegations.Delegation
  alias Firmowid.Finances
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.InvoiceMatching
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.SalesInvoiceExpectedTransaction
  alias Firmowid.Invoicing.SalesInvoiceTransaction
  alias Firmowid.Invoicing.StripePayment
  alias Firmowid.Invoicing.StripePayment.Worker.IssueInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.Taxes
  alias Firmowid.Timetracker
  alias Firmowid.Timetracker.LeaveRequest

  @writes ~w(skip_transaction_for_matching create_expected_transaction update_expected_transaction
             delete_expected_transaction skip_cost_invoice restore_cost_invoice delete_cost_invoice
             skip_sales_invoice restore_sales_invoice delete_sales_invoice_draft create_sales_invoice_client_link
             revoke_sales_invoice_client_link copy_sales_invoice_to_draft send_sales_invoice_email
             send_sales_invoice_payment_reminder create_sales_invoice_payment_reminder skip_overdue_costs
             restore_skipped_costs connect_transaction_delegation disconnect_transaction_delegation
             refuse_payment_match restore_payment_match)a
  # MCP has these too, beside the list that gives them their refs.
  @mcp_writes ~w(skip_cost_invoice restore_cost_invoice skip_overdue_costs restore_skipped_costs
                 update_expected_transaction)a
  @admin_writes ~w(delete_cost_invoice connect_transaction_delegation disconnect_transaction_delegation)a
  @issuer_writes ~w(delete_sales_invoice_draft create_sales_invoice_client_link revoke_sales_invoice_client_link
                    copy_sales_invoice_to_draft send_sales_invoice_email)a
  @team_writes ~w(create_organization_invite delete_organization_invite change_member_role
                  archive_member restore_member accept_leave_request decline_leave_request
                  request_stripe_invoice create_tax_year update_tax_year)a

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

    assert Enum.filter(@writes, &(&1 in AiTools.mcp())) -- @mcp_writes == []
    assert @writes -- (AiTools.api() ++ AiTools.script()) == @writes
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

  test "an administrator assigns one transfer to the advance of a business trip and takes it back",
       %{
         owner: owner,
         scope: scope
       } do
    admin = Scope.new!(owner, scope.tenant)
    trip = seed_trip(owner.member, Money.new!(:PLN, 100))
    [transfer, second] = for _transfer <- 1..2, do: seed_transaction(owner)

    suggest = fn transaction ->
      input = %{"input" => %{"transaction_id" => transaction.id}}
      assert {:ok, result} = run(admin, :suggest_transaction_delegations, input)
      Jason.decode!(result)
    end

    assert %{
             "suggestions" => [
               %{
                 "delegation_id" => trip_id,
                 "payment" => "advance",
                 "title" => "Wyjazd do klienta"
               }
             ],
             "already_paid" => []
           } = suggest.(transfer)

    assert trip_id == trip.id
    part = %{"delegation_id" => trip_id, "delegation_payment" => "advance"}

    connect = fn transaction ->
      run(admin, :connect_transaction_delegation, %{"id" => transaction.id, "input" => part})
    end

    for _repeated <- 1..2, do: assert({:ok, _result} = connect.(transfer))
    assert status(transfer, scope) == :matched

    # A part another transfer pays is left out, and the result says so.
    assert %{
             "suggestions" => [],
             "already_paid" => [%{"delegation_id" => ^trip_id, "payment" => "advance"}]
           } =
             suggest.(second)

    assert {:error, reason} = connect.(second)
    assert inspect(reason) =~ "Another transaction already pays this part of the business trip."
    assert status(second, scope) == :pending

    assert {:ok, _result} =
             run(admin, :disconnect_transaction_delegation, %{"id" => transfer.id})

    assert status(transfer, scope) == :pending
    assert {:ok, _result} = connect.(second)
  end

  test "a refused pair is neither proposed nor linked until it is allowed again", %{
    owner: owner,
    scope: scope
  } do
    {invoice, transfer} = seed_certain_pair(owner)
    pair = %{"input" => %{"invoice_id" => invoice.id, "transaction_id" => transfer.id}}

    match = fn ->
      InvoiceMatching.match_cost_invoices(InvoiceMatching.matcher_scope(scope.tenant))
    end

    assert proposed_transfers(scope) == [transfer.id]

    # Another company can neither refuse the pair nor learn of it.
    other = admin_fixture(%{plan: :przedsiebiorca})
    other_scope = Scope.new!(other, other.member.organization_id)
    assert {:error, _reason} = run(other_scope, :refuse_payment_match, pair)
    assert Core.list_inbox_snoozes!(scope: other_scope) == []
    assert Core.list_inbox_snoozes!(scope: scope) == []

    for _repeated <- 1..2 do
      assert {:ok, result} = run(scope, :refuse_payment_match, pair)
      assert %{"side" => "cost"} = Jason.decode!(result)
    end

    assert proposed_transfers(scope) == []
    assert match.() == :ok
    assert cost_status(invoice, scope) == :pending

    # The inbox stores the refusal of an overdue invoice under another id; both are taken back.
    Core.snooze_inbox_item!(Refusals.overdue_inbox_id(invoice, transfer), nil, scope: scope)
    assert {:ok, result} = run(scope, :restore_payment_match, pair)
    assert %{"can_be_proposed" => true} = Jason.decode!(result)
    assert match.() == :ok
    assert cost_status(invoice, scope) == :matched

    assert {:error, reason} = run(scope, :refuse_payment_match, pair)
    assert inspect(reason) =~ "The transfer is linked to this invoice. Unlink it first."
    assert Core.list_inbox_snoozes!(scope: scope) == []

    # A link a person undid stays refused.
    Invoicing.disconnect_cost_invoice_transactions!(invoice, [transfer.id], scope: scope)
    assert {:ok, _result} = run(scope, :refuse_payment_match, pair)
    assert Core.list_inbox_snoozes!(scope: scope) == []
    assert {:ok, result} = run(scope, :restore_payment_match, pair)
    assert %{"can_be_proposed" => false} = Jason.decode!(result)
  end

  test "a refusal hides the pair before and after the due date, and undoing it leaves it put aside for the days chosen",
       %{
         owner: owner,
         scope: scope
       } do
    {%{due_date: overdue} = invoice, transfer} = seed_certain_pair(owner)
    pair = %{"input" => %{"invoice_id" => invoice.id, "transaction_id" => transfer.id}}

    proposed = fn ->
      for due_date <- [Date.add(LocalDate.today(), 3), overdue] do
        invoice.id
        |> Invoicing.get_cost_invoice!(scope: scope)
        |> Ash.Seed.update!(%{due_date: due_date})

        proposed_transfers(scope)
      end
    end

    assert proposed.() == [[transfer.id], [transfer.id]]

    for id <- [Refusals.inbox_id(invoice, transfer), Refusals.overdue_inbox_id(invoice, transfer)] do
      %{until: until} = snooze = Core.snooze_inbox_item!(id, 7, scope: scope)

      assert {:ok, _result} = run(scope, :refuse_payment_match, pair)
      assert proposed.() == [[], []]

      assert {:ok, _result} = run(scope, :restore_payment_match, pair)
      assert [%{item_id: ^id, until: ^until}] = Core.list_inbox_snoozes!(scope: scope)
      Core.restore_inbox_item!(snooze, scope: scope)
    end

    # The inbox refused the overdue pair before: the tool adds nothing, and takes that refusal back.
    Core.snooze_inbox_item!(Refusals.overdue_inbox_id(invoice, transfer), nil, scope: scope)

    stored = fn ->
      for item <- Core.list_inbox_snoozes!(scope: scope), do: {item.item_id, item.updated_at}
    end

    [_refusal] = refused = stored.()
    assert {:ok, _result} = run(scope, :refuse_payment_match, pair)
    assert stored.() == refused

    assert {:ok, _result} = run(scope, :restore_payment_match, pair)
    assert stored.() == []
    assert proposed.() == [[transfer.id], [transfer.id]]
  end

  test "a transfer that paid only a part of an invoice is linked to it, so the pair is not refused",
       %{
         owner: owner,
         scope: scope
       } do
    invoice = seed_overdue_invoice(scope)
    transfer = owner |> seed_transaction() |> Ash.Seed.update!(%{amount: Money.new!(:PLN, 10)})
    Invoicing.connect_sales_invoice_transactions!(invoice, [transfer.id], scope: scope)
    assert sales_status(invoice, scope) == :pending

    pair = %{"input" => %{"invoice_id" => invoice.id, "transaction_id" => transfer.id}}
    assert {:error, reason} = run(scope, :refuse_payment_match, pair)
    assert inspect(reason) =~ "The transfer is linked to this invoice. Unlink it first."
    assert Core.list_inbox_snoozes!(scope: scope) == []

    # Another transfer may still be refused while the invoice waits for the rest.
    other = %{
      "input" => %{"invoice_id" => invoice.id, "transaction_id" => seed_transaction(owner).id}
    }

    assert {:ok, _result} = run(scope, :refuse_payment_match, other)
  end

  test "a pair linked through the expected payment of an invoice paid on issue is not refused", %{
    owner: owner,
    scope: scope
  } do
    invoice = seed_sales_invoice(scope)
    transfer = seed_transaction(owner)
    expected = seed_expected(scope)

    Ash.Seed.seed!(SalesInvoiceExpectedTransaction, %{
      organization_id: scope.tenant,
      sales_invoice_id: invoice.id,
      expected_transaction_id: expected.id
    })

    Finances.connect_expected_transaction_transactions!(expected, [transfer.id], scope: scope)
    pair = %{"input" => %{"invoice_id" => invoice.id, "transaction_id" => transfer.id}}

    assert {:error, reason} = run(scope, :refuse_payment_match, pair)

    assert inspect(reason) =~
             "The transfer pays this invoice's expected payment. Unlink it from there first."

    assert Core.list_inbox_snoozes!(scope: scope) == []

    Finances.disconnect_expected_transaction_transactions!(expected, [transfer.id], scope: scope)
    assert {:ok, _result} = run(scope, :refuse_payment_match, pair)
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

  test "expectations of the tax forecast and of a paid invoice take another date, but are not renamed or deleted",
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
                 "input" => %{"description" => "Czynsz"}
               })

      assert {:ok, _result} =
               run(scope, :update_expected_transaction, %{
                 "id" => expected.id,
                 "input" => %{"date" => "2026-12-31"}
               })

      assert Finances.get_expected_transaction!(expected.id, scope: scope).date == ~D[2026-12-31]
      assert {:ok, _result} = run(scope, :restore_expected_transaction, %{"id" => expected.id})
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
      seed_cost_invoice(scope, %{
        invoice_type: :kor,
        original_invoice_ksef_number: "KSEF-1",
        amount: Money.new!(:PLN, 0)
      })

    assert {:error, _reason} = run(scope, :skip_cost_invoice, %{"id" => correction.id})

    Invoicing.connect_cost_invoice_transactions!(invoice, [seed_transaction(owner).id], scope: scope)

    assert {:error, _reason} = run(scope, :skip_cost_invoice, %{"id" => invoice.id})
    refute Invoicing.get_cost_invoice!(invoice.id, scope: scope).skip_invoicing
  end

  test "overdue costs in the inbox are skipped together and restored", %{
    scope: scope
  } do
    late =
      seed_cost_invoice(scope, %{invoice_identifier: "FV/LATE", payment_method: :bank_transfer})

    kept =
      seed_cost_invoice(scope, %{invoice_identifier: "FV/KEPT", payment_method: :bank_transfer})

    assert %{"FV/LATE" => ref, "FV/KEPT" => kept_ref} = overdue_costs(scope, :waiting)
    assert overdue_costs(scope, :skipped) == %{}

    skip = %{"input" => %{"refs" => [ref, ref, "00000000"], "explanation" => "Stare koszty."}}
    assert {:ok, result} = run(scope, :skip_overdue_costs, skip)
    assert %{"skipped" => 1, "left_as_is" => ["00000000"]} = Jason.decode!(result)
    assert overdue_costs(scope, :waiting) == %{"FV/KEPT" => kept_ref}
    assert overdue_costs(scope, :skipped) == %{"FV/LATE" => ref}
    assert cost_status(late, scope) == :skipped
    assert cost_status(kept, scope) == :pending

    # One put aside is not skipped: neither another plan nor restoring touches it.
    Core.snooze_inbox_item!("overdue-cost-#{kept.id}", 7, scope: scope)
    again = %{"input" => %{"refs" => [ref, kept_ref], "explanation" => "Stare koszty."}}
    assert {:ok, result} = run(scope, :skip_overdue_costs, again)
    assert %{"skipped" => 0} = Jason.decode!(result)
    assert cost_status(kept, scope) == :pending

    restore = %{"input" => %{"refs" => [ref, kept_ref]}}
    assert {:ok, result} = run(scope, :restore_skipped_costs, restore)
    assert %{"restored" => 1, "left_as_is" => [^kept_ref]} = Jason.decode!(result)
    assert cost_status(late, scope) == :pending
    assert overdue_costs(scope, :waiting) == %{"FV/LATE" => ref}

    # Another company neither sees the cost nor skips it.
    other = admin_fixture(%{plan: :przedsiebiorca})
    other_scope = Scope.new!(other, other.member.organization_id)
    assert overdue_costs(other_scope, :waiting) == %{}
    assert {:ok, result} = run(other_scope, :skip_overdue_costs, skip)
    assert %{"skipped" => 0} = Jason.decode!(result)
    assert overdue_costs(scope, :waiting) == %{"FV/LATE" => ref}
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

  test "an invoice whose correction holds a transfer is refused like a paid one, until the transfer is unlinked",
       %{owner: owner, scope: scope} do
    invoice = seed_sales_invoice(scope)

    correction =
      seed_sales_invoice(scope, %{ksef_invoice_kind: :kor, corrected_invoice_id: invoice.id})

    transfer = seed_transaction(owner)

    # Transfers are no longer linked to a correction, but older links stay.
    Ash.Seed.seed!(SalesInvoiceTransaction, %{
      sales_invoice_id: correction.id,
      transaction_id: transfer.id,
      organization_id: scope.tenant
    })

    assert {:error, reason} = run(scope, :skip_sales_invoice, %{"id" => invoice.id})
    assert inspect(reason) =~ "already matched with a payment"
    refute Invoicing.get_sales_invoice!(invoice.id, scope: scope).skip_invoicing

    Invoicing.disconnect_sales_invoice_transactions!(correction, [transfer.id], scope: scope)

    assert {:ok, _result} = run(scope, :skip_sales_invoice, %{"id" => invoice.id})
    assert sales_status(invoice, scope) == :skipped
  end

  test "a stated part leaves the invoice waiting for the rest, hidden from who only issues invoices",
       %{
         owner: owner,
         scope: scope
       } do
    invoice = seed_overdue_invoice(scope)

    %{effective_amount_due: due} = Ash.load!(invoice, [:effective_amount_due], scope: scope)

    transfer = owner |> seed_transaction() |> Ash.Seed.update!(%{amount: Money.mult!(due, 2)})
    part = Money.sub!(due, Money.new!(:PLN, 10))

    assert {:ok, result} =
             run(scope, :connect_sales_invoice_transactions, %{
               "id" => invoice.id,
               "input" => %{
                 "transaction_ids" => [transfer.id],
                 "amount" => %{"amount" => to_string(Money.to_decimal(part)), "currency" => "PLN"}
               }
             })

    assert %{"outstanding_amount" => %{"amount" => left}} = Jason.decode!(result)
    assert Decimal.equal?(Decimal.new(left), 10)
    assert sales_status(invoice, scope) == :pending

    assert {:ok, listed} = run(scope, :list_sales_invoices, %{})
    assert listed =~ "outstanding_amount"
    assert {:ok, hidden} = run(issuer_scope(scope), :list_sales_invoices, %{})
    refute hidden =~ ~s("outstanding_amount":{"amount")
  end

  test "a connect tool gives the reason of a refusal and does not offer to skip the check", %{
    owner: owner,
    scope: scope
  } do
    connect =
      Enum.find(ToolPolicy.tools(scope), &(&1.name == :connect_sales_invoice_transactions))

    refute inspect(AshAi.Tools.parameter_schema(connect, strict: false)) =~ "known_payment"

    invoice = seed_sales_invoice(scope)

    correction =
      seed_sales_invoice(scope, %{ksef_invoice_kind: :kor, corrected_invoice_id: invoice.id})

    assert {:error, reason} =
             run(scope, :connect_sales_invoice_transactions, %{
               "id" => correction.id,
               "input" => %{"transaction_ids" => [seed_transaction(owner).id]}
             })

    assert inspect(reason) =~ "A correction is settled with the invoice it corrects."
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

  test "a payment reminder asks for what is still due, and only while an overdue invoice waits for it",
       %{
         owner: owner,
         scope: scope
       } do
    ksef_number = "1234567890-20260105-0123456789AB-CD"
    invoice = seed_overdue_invoice(scope, %{buyer_type: :company, ksef_number: ksef_number})

    text = reminder(scope, invoice)
    token = Invoicing.get_sales_invoice!(invoice.id, scope: scope).share_token

    assert text =~ "za fakturę #{invoice.invoice_number}. Termin minął 15 stycznia 2026."
    assert text =~ ~r/^Do zapłaty: 123,00\szł$/mu
    assert text =~ "Numer konta: DE99123456781234567812"
    assert text =~ "Tytuł przelewu: #{ksef_number}, #{invoice.invoice_number}\n"
    assert text =~ "/faktura/#{token}"
    assert text =~ "Jeśli płatność została już wysłana, prosimy pominąć tę wiadomość."

    # A correction changes the amount and the account, but the client still pays the same invoice.
    correction =
      seed_overdue_invoice(scope, %{
        ksef_invoice_kind: :kor,
        corrected_invoice_id: invoice.id,
        ksef_number: "1234567890-20260106-0123456789AB-CD",
        seller_account_number: "PL61109010140000071219812874",
        sales_invoice_items: [
          base_item_attrs(%{organization_id: scope.tenant, unit_price: Decimal.new("50.00")})
        ]
      })

    text = reminder(scope, invoice)
    assert text =~ ~r/^Do zapłaty: 61,50\szł$/mu
    assert text =~ "Numer konta: PL61109010140000071219812874"
    refute text =~ "DE99123456781234567812"
    assert text =~ "Tytuł przelewu: #{invoice.invoice_number}\n"
    refute text =~ correction.invoice_number

    foreign = seed_overdue_invoice(scope, %{buyer_country: "DE"})

    assert reminder(scope, foreign) =~
             "This is a reminder to pay invoice #{foreign.invoice_number}."

    not_due = seed_overdue_invoice(scope, %{due_date: Date.add(Date.utc_today(), 14)})
    skipped = seed_overdue_invoice(scope, %{skip_invoicing: true})
    paid = seed_overdue_invoice(scope)

    Invoicing.connect_sales_invoice_transactions!(paid, [seed_transaction(owner).id], scope: scope)

    other = admin_fixture(%{plan: :przedsiebiorca})
    other_scope = Scope.new!(other, other.member.organization_id)
    of_another_company = seed_overdue_invoice(other_scope)

    for {refused, owner_scope} <- [
          {correction, scope},
          {not_due, scope},
          {skipped, scope},
          {paid, scope},
          {of_another_company, other_scope}
        ] do
      assert {:error, _reason} =
               run(scope, :create_sales_invoice_payment_reminder, %{
                 "input" => %{"invoice_id" => refused.id}
               })

      assert Invoicing.get_sales_invoice!(refused.id, scope: owner_scope).share_token == nil
    end
  end

  test "a copied draft takes the corrected data and new dates, not the number or the payment", %{
    scope: scope
  } do
    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{address: "ul. Sprzedawcy 3, Gdańsk"})

    buyer = %{
      sale_date: ~D[2026-01-05],
      payment_method: :cash,
      buyer_type: :company,
      buyer_country: "PL",
      buyer_id: "1111111111",
      buyer_full_name: "Acme Sp. z o.o.",
      buyer_address: "ul. Przykładowa 1, Warszawa"
    }

    item = %{
      organization_id: scope.tenant,
      index: 0,
      name: "Consulting",
      quantity: Decimal.new(1),
      unit: "szt",
      unit_price: Decimal.new(100),
      vat_rate: "23"
    }

    invoice =
      seed_sales_invoice(
        scope,
        Map.merge(buyer, %{paid_on: ~D[2026-01-05], sales_invoice_items: [item]})
      )

    seed_sales_invoice(
      scope,
      Map.merge(buyer, %{
        ksef_invoice_kind: :kor,
        corrected_invoice_id: invoice.id,
        issue_date: ~D[2026-01-06],
        locked_at: ~U[2026-01-06 10:00:00Z],
        ksef_number: "1111111111-20260106-AAAAAAAAAAAA-AA",
        # A correction keeps an item it removes with a zero quantity.
        sales_invoice_items: [
          %{item | unit_price: Decimal.new(80)},
          %{item | index: 1, name: "Removed", quantity: Decimal.new(0)}
        ]
      })
    )

    arguments = %{
      "input" => %{
        "invoice_id" => invoice.id,
        "sale_date" => "2026-02-01",
        "due_date" => "2026-02-15"
      }
    }

    assert {:ok, _result} = run(issuer_scope(scope), :copy_sales_invoice_to_draft, arguments)

    assert [draft] =
             %{}
             |> Invoicing.list_sales_invoices!(
               scope: scope,
               page: false,
               load: [:sales_invoice_items]
             )
             |> Enum.filter(&is_nil(&1.invoice_number))

    assert %{
             buyer_id: "1111111111",
             ksef_invoice_kind: :vat,
             sale_date: ~D[2026-02-01],
             due_date: ~D[2026-02-15],
             paid_on: nil,
             corrected_invoice_id: nil
           } = draft

    assert [%{name: "Consulting", unit_price: price}] = draft.sales_invoice_items
    assert Decimal.equal?(price, 80)

    seed_sales_invoice(
      scope,
      Map.merge(buyer, %{
        ksef_invoice_kind: :kor,
        corrected_invoice_id: invoice.id,
        issue_date: ~D[2026-01-07],
        locked_at: ~U[2026-01-07 10:00:00Z],
        ksef_number: "1111111111-20260107-AAAAAAAAAAAA-AA",
        sales_invoice_items: [%{item | unit_price: Decimal.new(80), quantity: Decimal.new(0)}]
      })
    )

    # A cancelled invoice is copied as it was before the correction that zeroed it.
    copied =
      Invoicing.copy_sales_invoice_to_draft!(
        %{invoice_id: invoice.id, sale_date: ~D[2026-02-01], due_date: ~D[2026-02-15]},
        scope: scope
      )

    assert [%{quantity: quantity, unit_price: price}] =
             Ash.load!(copied, :sales_invoice_items, scope: scope).sales_invoice_items

    assert Decimal.equal?(quantity, 1)
    assert Decimal.equal?(price, 80)
  end

  test "an accepted invoice is e-mailed only to its counterparty's address", %{
    owner: owner,
    scope: scope
  } do
    client = valid_counterparty_fixture!(owner, %{email: "client@example.com"})

    accepted = %{
      counterparty_id: client.id,
      ksef_number: "KSEF-1",
      buyer_email: "old@example.com"
    }

    invoice = seed_sales_invoice(scope, accepted)
    waiting = seed_sales_invoice(scope, %{accepted | ksef_number: nil})

    Oban.Testing.with_testing_mode(:manual, fn ->
      for {id, address} <- [{invoice.id, "old@example.com"}, {waiting.id, "client@example.com"}] do
        assert {:error, _reason} =
                 run(scope, :send_sales_invoice_email, %{
                   "input" => %{"invoice_id" => id, "recipient_email" => address}
                 })
      end

      refute_enqueued_email_job(invoice, :basic)
      refute_enqueued_email_job(waiting, :basic)

      assert {:ok, _result} =
               run(issuer_scope(scope), :send_sales_invoice_email, %{
                 "input" => %{
                   "invoice_id" => invoice.id,
                   "recipient_email" => "client@example.com"
                 }
               })

      assert_enqueued_email_job(invoice, :basic)
    end)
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

    assert {:error, _reason} =
             run(scope, :send_sales_invoice_email, %{
               "input" => %{"invoice_id" => issued.id, "recipient_email" => "client@example.com"}
             })

    assert %{share_token: nil, skip_invoicing: false} =
             Invoicing.get_sales_invoice!(issued.id, scope: other_scope)

    assert status(transaction, other_scope) == :pending
    assert Finances.get_expected_transaction!(expected.id, scope: other_scope)
  end

  test "only an admin gets the team writes, each asks for approval, and only the assistant has them",
       %{owner: owner, scope: scope} do
    tools = owner |> Scope.new!(scope.tenant) |> ToolPolicy.tools()

    for name <- @team_writes do
      assert ToolPolicy.approve(%{name: to_string(name)}, tools) == :ask
    end

    for role <- [:employee, :sales_invoicing, :invoicing, :accountant] do
      member = user_in_org_fixture(scope.tenant, %{role: role})
      names = member |> Scope.new!(scope.tenant) |> ToolPolicy.tools() |> Enum.map(& &1.name)

      assert Enum.filter(@team_writes, &(&1 in names)) == [],
             "#{role} sees a write it may not use"
    end

    assert @team_writes -- (AiTools.mcp() ++ AiTools.api() ++ AiTools.script()) == @team_writes
  end

  test "an invitation is created without its code reaching the model, and deleted", %{
    owner: owner,
    scope: scope
  } do
    admin = Scope.new!(owner, scope.tenant)
    tool = Enum.find(ToolPolicy.tools(admin), &(&1.name == :create_organization_invite))
    context = %{actor: admin.actor, tenant: admin.tenant}

    assert {:ok, result, raw} =
             AshAi.Tools.execute(tool, %{"input" => %{"role" => "accountant"}}, context)

    assert [invite] = Core.list_invites!(scope: admin)
    assert invite.role == :accountant
    assert invite.issued_by_id == owner.id
    assert %{"id" => id} = Jason.decode!(result)
    assert id == invite.id

    # The result is what the model reads and the conversation keeps; the record is what a log would show.
    for exposed <- [result, inspect(raw), inspect(invite)] do
      refute exposed =~ invite.invite_code
    end

    listing = Enum.find(Operations.available(admin), &(&1.name == :list_organization_invites))
    refute Operations.describe(listing) =~ "invite_code"

    assert {:ok, listed} =
             Operations.call([listing], "list_organization_invites", %{"all" => true}, admin, %{})

    refute inspect(listed) =~ invite.invite_code

    assert {:ok, _result} = run(admin, :delete_organization_invite, %{"id" => invite.id})
    assert [] == Core.list_invites!(scope: admin)
  end

  test "a superuser working as the admin cannot invite through the assistant", %{
    owner: owner,
    scope: scope
  } do
    names =
      owner
      |> Core.mark_impersonated()
      |> Scope.new!(scope.tenant)
      |> ToolPolicy.tools()
      |> Enum.map(& &1.name)

    refute :create_organization_invite in names
    assert :change_member_role in names
  end

  test "a person's role is changed, and they are archived and restored", %{
    owner: owner,
    scope: scope
  } do
    admin = Scope.new!(owner, scope.tenant)
    employee = user_in_org_fixture(scope.tenant)
    id = employee.member.id
    Core.create_invite!(%{}, scope: admin)

    assert {:ok, result} =
             run(admin, :change_member_role, %{"id" => id, "input" => %{"role" => "invoicing"}})

    assert result |> Jason.decode!() |> Map.keys() |> Enum.sort() == ["id", "role"]
    assert Core.get_member!(id, scope: admin).role == :invoicing

    assert {:ok, _result} = run(admin, :archive_member, %{"id" => id})
    assert %{archived_at: %Date{}, suspended_by_plan_at: nil} = Core.get_member!(id, scope: admin)
    assert [] == Core.list_invites!(scope: admin)

    assert {:ok, _result} = run(admin, :restore_member, %{"id" => id})
    assert %{archived_at: nil, role: :invoicing} = Core.get_member!(id, scope: admin)
  end

  test "an admin's own access, the owner's and another company's people are out of reach", %{
    owner: owner,
    scope: scope
  } do
    admin = user_in_org_fixture(scope.tenant, %{role: :admin})
    outsider = admin_fixture()
    admin_scope = Scope.new!(admin, scope.tenant)

    for {person, reader} <- [{admin, admin_scope}, {owner, admin_scope}, {outsider, nil}] do
      id = person.member.id

      assert {:error, _reason} =
               run(admin_scope, :change_member_role, %{
                 "id" => id,
                 "input" => %{"role" => "employee"}
               })

      assert {:error, _reason} = run(admin_scope, :archive_member, %{"id" => id})

      reader = reader || Scope.new!(outsider, outsider.member.organization_id)
      assert %{role: :admin, archived_at: nil} = Core.get_member!(id, scope: reader)
    end
  end

  test "an admin decides on a leave request once, and its reason and note never reach the model",
       %{
         owner: owner,
         scope: scope
       } do
    admin = Scope.new!(owner, scope.tenant)
    leave = seed_leave(scope, %{category: :leave, reason: :sick})

    absence =
      seed_leave(scope, %{category: :absence, reason: :indisposition, starts_on: ~D[2030-02-01]})

    assert {:error, refusal} = run(admin, :decline_leave_request, %{"id" => absence.id})
    assert {:ok, accepted} = run(admin, :accept_leave_request, %{"id" => absence.id})
    assert {:ok, declined} = run(admin, :decline_leave_request, %{"id" => leave.id})
    assert {:error, late} = run(admin, :accept_leave_request, %{"id" => leave.id})

    assert Timetracker.get_leave_request!(absence.id, scope: admin).status == :accepted
    assert Timetracker.get_leave_request!(leave.id, scope: admin).status == :declined

    for answer <- [refusal, accepted, declined, late] do
      refute inspect(answer) =~ "gorączka"
      refute inspect(answer) =~ ~r/sick|indisposition/
    end
  end

  test "an admin asks again for the invoice of a skipped or failed Stripe payment only", %{
    owner: owner,
    scope: scope
  } do
    admin = Scope.new!(owner, scope.tenant)

    Oban.Testing.with_testing_mode(:manual, fn ->
      for status <- [:skipped, :failed] do
        payment = seed_payment(scope, status)

        assert {:ok, result} = run(admin, :request_stripe_invoice, %{"id" => payment.id})
        assert %{"status" => "pending"} = Jason.decode!(result)
        assert_enqueued(worker: IssueInvoice, args: %{primary_key: %{id: payment.id}})
      end

      for status <- [:pending, :invoiced, :untaxed] do
        payment = seed_payment(scope, status)
        assert {:error, _reason} = run(admin, :request_stripe_invoice, %{"id" => payment.id})
        assert Invoicing.get_stripe_payment!(payment.id, scope: admin).status == status
      end
    end)
  end

  test "an admin saves the tax settings of a year once, then replaces them", %{
    owner: owner,
    scope: scope
  } do
    admin = Scope.new!(owner, scope.tenant)
    other = user_in_org_fixture(scope.tenant)
    set_legal_form(admin, :civil_partnership)
    partners = [tax_partner(owner, 60), tax_partner(other, 40)]
    input = tax_input(%{"year" => 2030, "partners" => partners})

    assert {:ok, result} = run(admin, :create_tax_year, %{"input" => input})
    assert %{"id" => id} = Jason.decode!(result)
    assert {:error, _reason} = run(admin, :create_tax_year, %{"input" => input})

    # Shares that do not add up to 100 save nothing.
    halves = tax_input(%{"partners" => [tax_partner(owner, 50), tax_partner(other, 40)]})
    assert {:error, _reason} = run(admin, :update_tax_year, %{"id" => id, "input" => halves})

    assert [%{vat_period: :monthly}] =
             saved = Taxes.list_tax_years!(%{}, scope: admin, load: [:partners])

    assert saved |> hd() |> shares() == [40, 60]

    later =
      tax_input(%{
        "vat_period" => "quarterly",
        "partners" => [tax_partner(owner, 70), tax_partner(other, 30)]
      })

    assert {:ok, _result} = run(admin, :update_tax_year, %{"id" => id, "input" => later})

    assert [%{vat_period: :quarterly} = year] =
             Taxes.list_tax_years!(%{}, scope: admin, load: [:partners])

    assert shares(year) == [30, 70]

    outsider = admin_fixture(%{plan: :przedsiebiorca})
    stranger = Scope.new!(outsider, outsider.member.organization_id)
    assert {:error, _reason} = run(stranger, :update_tax_year, %{"id" => id, "input" => input})
  end

  test "another company's leave requests and Stripe payments are out of reach", %{scope: scope} do
    outsider = admin_fixture(%{plan: :przedsiebiorca})
    admin = Scope.new!(outsider, outsider.member.organization_id)
    leave = seed_leave(scope, %{category: :leave, reason: :vacation})
    payment = seed_payment(scope, :skipped)

    assert {:error, _reason} = run(admin, :accept_leave_request, %{"id" => leave.id})
    assert {:error, _reason} = run(admin, :decline_leave_request, %{"id" => leave.id})
    assert {:error, _reason} = run(admin, :request_stripe_invoice, %{"id" => payment.id})
  end

  # Runs the tool as the assistant does once its card is approved.
  defp run(scope, name, arguments) do
    tool = Enum.find(ToolPolicy.tools(scope), &(&1.name == name))

    with {:ok, result, _raw} <-
           AshAi.Tools.execute(tool, arguments, %{actor: scope.actor, tenant: scope.tenant}),
         do: {:ok, result}
  end

  test "a payment reminder names the account the latest correction asks to pay to", %{
    scope: scope
  } do
    correct = fn invoice, attributes ->
      seed_overdue_invoice(
        scope,
        Map.merge(%{ksef_invoice_kind: :kor, corrected_invoice_id: invoice.id}, attributes)
      )
    end

    in_cash = seed_overdue_invoice(scope, %{payment_method: :cash, seller_account_number: nil})
    correct.(in_cash, %{seller_account_number: "PL61109010140000071219812874"})
    text = reminder(scope, in_cash)
    assert text =~ "Numer konta: PL61109010140000071219812874"
    assert text =~ "Tytuł przelewu: #{in_cash.invoice_number}"

    # A factor collects the payment, so the seller's account would be the wrong one.
    factored = seed_overdue_invoice(scope)

    correct.(factored, %{
      third_parties: [
        %{
          organization_id: scope.tenant,
          index: 0,
          role: :factor,
          account_number: "PL61109010140000071219812874"
        }
      ]
    })

    refute reminder(scope, factored) =~ "Numer konta"
  end

  defp reminder(scope, invoice) do
    assert {:ok, result} =
             run(scope, :create_sales_invoice_payment_reminder, %{
               "input" => %{"invoice_id" => invoice.id}
             })

    Jason.decode!(result)["text"]
  end

  defp status(transaction, scope) do
    Finances.get_transaction!(transaction.id, scope: scope, load: [:reconciliation_status]).reconciliation_status
  end

  defp overdue_costs(scope, state) do
    {:ok, result} =
      run(scope, :list_inbox_overdue_costs, %{"input" => %{"state" => to_string(state)}})

    result |> Jason.decode!() |> Map.new(&{&1["number"], &1["ref"]})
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

  defp seed_overdue_invoice(scope, attributes \\ %{}) do
    overdue = %{
      buyer_country: "PL",
      currency: "PLN",
      issue_date: ~D[2026-01-05],
      due_date: ~D[2026-01-15],
      sales_invoice_items: [base_item_attrs(%{organization_id: scope.tenant})]
    }

    seed_sales_invoice(scope, base_invoice_attrs() |> Map.merge(overdue) |> Map.merge(attributes))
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

  defp set_legal_form(scope, legal_form) do
    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Core.update_organization!(%{legal_form: legal_form, is_vat_payer: true}, scope: scope)
  end

  # The arguments as the model sends them: every setting, null included.
  defp tax_input(attributes) do
    Map.merge(
      %{
        "vat_period" => "monthly",
        "cit_rate" => nil,
        "cit_advances" => nil,
        "accident_insurance_rate" => "1.67"
      },
      attributes
    )
  end

  defp tax_partner(user, share) do
    %{
      "member_id" => user.member.id,
      "profit_share" => share,
      "income_tax" => "flat_tax",
      "lump_sum_rate" => nil,
      "pit_advances" => "monthly",
      "social_insurance" => "full",
      "voluntary_sickness" => false
    }
  end

  defp shares(year), do: year.partners |> Enum.map(&Decimal.to_integer(&1.profit_share)) |> Enum.sort()

  defp seed_leave(scope, attributes) do
    starts_on = Map.get(attributes, :starts_on, ~D[2030-01-07])

    Ash.Seed.seed!(
      LeaveRequest,
      Map.merge(attributes, %{
        member_id: scope.actor.member.id,
        starts_on: starts_on,
        ends_on: Date.add(starts_on, 2),
        note: "gorączka"
      }),
      tenant: scope.tenant
    )
  end

  defp seed_payment(scope, status) do
    Ash.Seed.seed!(
      StripePayment,
      %{
        payment_intent_id: "pi_test_#{status}",
        paid_at: ~U[2026-12-01 10:00:00Z],
        amount: Decimal.new("123.00"),
        currency: "PLN",
        status: status
      },
      tenant: scope.tenant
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

  defp proposed_transfers(scope) do
    {:ok, result} = run(scope, :list_payment_proposals, %{"input" => %{}})
    for proposal <- Jason.decode!(result)["proposals"], do: proposal["transaction_id"]
  end

  # An overdue cost and its transfer, which automatic matching links by itself.
  defp seed_certain_pair(user) do
    day = Date.add(LocalDate.today(), -40)
    organization_id = user.member.organization_id
    amount = Money.new!(:PLN, "-1230.00")

    invoice =
      Ash.Seed.seed!(CostInvoice, %{
        organization_id: organization_id,
        invoice_identifier: "FV/7/2026",
        issue_date: Date.add(day, -14),
        due_date: day,
        payment_method: :bank_transfer,
        seller: "Drukarnia Wzór",
        seller_display_name: "Drukarnia Wzór",
        amount: amount
      })

    transfer =
      Ash.Seed.seed!(Transaction, %{
        organization_id: organization_id,
        bank_account_id: bank_account_fixture!(user).id,
        amount: amount,
        creditor_name: "Drukarnia Wzór",
        remittance_information_unstructured: "FV/7/2026",
        booking_date: day,
        value_date: day
      })

    {invoice, transfer}
  end

  # Approved, so its advance may be paid; the dates are those of `seed_transaction/1`.
  defp seed_trip(member, advance) do
    Ash.Seed.seed!(Delegation, %{
      organization_id: member.organization_id,
      member_id: member.id,
      status: :in_progress,
      advance_amount: advance,
      title: "Wyjazd do klienta",
      billing_month: ~D[2026-01-01],
      command_date: ~D[2026-01-05],
      destination: "Kraków",
      transport_types: [:railway],
      purpose: "Spotkanie z klientem",
      expected_cost: Money.new!(:PLN, 500),
      start_date: ~D[2026-01-12],
      end_date: ~D[2026-01-13],
      reference: "TRIP-#{System.unique_integer([:positive])}"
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
