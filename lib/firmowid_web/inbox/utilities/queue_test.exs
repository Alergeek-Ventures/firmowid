defmodule FirmowidWeb.Inbox.Utilities.QueueTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures

  alias Firmowid.Core.Member
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CostInvoiceTransaction
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Ksef.Credential
  alias Firmowid.Scope
  alias Firmowid.Timetracker.LeaveRequest
  alias FirmowidWeb.Inbox.Utilities.CompanyQueue
  alias FirmowidWeb.Inbox.Utilities.Decisions
  alias FirmowidWeb.Inbox.Utilities.Queue
  alias FirmowidWeb.Inbox.Utilities.Queue.Books

  test "the month shows the income of the whole month, like the analysis" do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)

    seed_sales_invoice!(
      %{
        invoice_number: "FV/1/11/2026",
        buyer_full_name: "Buyer",
        buyer_display_name: "Buyer",
        seller_display_name: "Our Company",
        sale_date: ~D[2026-11-20],
        issue_date: ~D[2026-11-20],
        due_date: ~D[2026-11-20],
        payment_method: :transfer,
        currency: "PLN",
        buyer_type: :company,
        skip_invoicing: true,
        sales_invoice_items: [
          %{name: "Service", quantity: 1, unit: "pcs", unit_price: Decimal.new("1000.00")}
        ]
      },
      scope: scope
    )

    analysis_month =
      Firmowid.Analysis.get_organization_totals(~D[2026-11-01], ~D[2026-11-30], [], scope)

    assert [%{side: :sales, value: income}, %{side: :cost}] = Queue.month(scope, ~D[2026-11-10])
    refute Decimal.equal?(analysis_month.total_income, 0)

    assert income ==
             Money.to_string!(Money.new(:PLN, analysis_month.total_income),
               fractional_digits: 0,
               minimum_grouping_digits: 1
             )
  end

  test "a leave request from a member without an account still leads to their page" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = Scope.new!(admin, organization_id)
    organization = Firmowid.Core.get_organization!(organization_id, scope: scope)

    member =
      Ash.Seed.seed!(Member, %{
        organization_id: organization_id,
        name: "Jan Kowalski"
      })

    leave_request =
      Ash.Seed.seed!(LeaveRequest, %{
        organization_id: organization_id,
        member_id: member.id,
        starts_on: ~D[2026-03-02],
        ends_on: ~D[2026-03-03],
        category: :leave,
        reason: :vacation,
        status: :pending
      })

    item = item(scope, organization, ~D[2026-03-01], "leave-#{leave_request.id}")

    assert item.person == "Jan Kowalski"
    assert item.page.href == "/zarzadzanie/pracownicy/#{member.id}/urlopy"
  end

  test "the decision on a leave request stays with its member for seven days" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = Scope.new!(admin, organization_id)
    organization = Firmowid.Core.get_organization!(organization_id, scope: scope)
    other = Ash.Seed.seed!(Member, %{organization_id: organization_id, name: "Jan Kowalski"})

    seed = fn member_id, month, status ->
      Ash.Seed.seed!(LeaveRequest, %{
        organization_id: organization_id,
        member_id: member_id,
        starts_on: Date.new!(2026, month, 2),
        ends_on: Date.new!(2026, month, 3),
        category: :leave,
        reason: :vacation,
        status: status,
        # Half past midnight on 2 March in Poland.
        updated_at: ~U[2026-03-01 23:30:00.000000Z]
      }).id
    end

    accepted = seed.(admin.member.id, 4, :accepted)
    declined = seed.(admin.member.id, 5, :declined)
    seed.(admin.member.id, 6, :pending)
    seed.(other.id, 4, :accepted)

    ids = fn today -> for item <- Queue.items(:me, scope, organization, today), do: item.id end

    assert ids.(~D[2026-03-08]) == ["leave-decided-#{accepted}", "leave-decided-#{declined}"]

    assert ids.(~D[2026-03-09]) == []
  end

  test "a transfer misses its invoice only once KSeF had a week to bring it, and never a tax or an own transfer" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = Scope.new!(admin, organization_id)
    organization = Firmowid.Core.get_organization!(organization_id, scope: scope)
    account = bank_account_fixture_for_organization!(organization_id)
    own_account = bank_account_fixture_for_organization!(organization_id)

    transfer = fn name, creditor_account, date ->
      Ash.Seed.seed!(Transaction, %{
        bank_account_id: account.id,
        organization_id: organization_id,
        amount: Money.new!(:PLN, "-123.00"),
        creditor_name: name,
        creditor_account: creditor_account,
        booking_date: date,
        value_date: date
      }).id
    end

    invoiced = fn name, creditor_account, date, ksef_number ->
      Ash.Seed.seed!(CostInvoiceTransaction, %{
        organization_id: organization_id,
        transaction_id: transfer.(name, creditor_account, date),
        cost_invoice_id: seed_cost_invoice!(organization_id, name, date, ksef_number).id
      })
    end

    polish = "PL61114020040000310212345678"
    card_operator = "PL27114020040000300201355387"

    late = transfer.("Acme Sp. z o.o.", polish, ~D[2026-11-13])
    transfer.("Acme Sp. z o.o.", polish, ~D[2026-11-14])
    foreign = transfer.("Example Ltd", nil, ~D[2026-11-19])
    transfer.("Urząd Skarbowy", "PL05101000712221234567890000", ~D[2026-11-02])
    transfer.("Test Owner", own_account.iban, ~D[2026-11-02])

    # The last payment to the same name tells, wherever this one goes.
    invoiced.("Piekarnia Żuk", nil, ~D[2026-08-05], nil)
    invoiced.("Piekarnia Żuk", nil, ~D[2026-10-05], "KSEF-1")
    transfer.("PIEKARNIA ŻUK", nil, ~D[2026-11-19])
    invoiced.("Example Hosting", polish, ~D[2026-08-05], "KSEF-2")
    invoiced.("Example Hosting", polish, ~D[2026-10-05], nil)
    outside_ksef = transfer.("Example Hosting", polish, ~D[2026-11-19])

    # An account that collects for many sellers says nothing of this one.
    earlier =
      for name <- ["Sklep A", "Sklep B"], do: transfer.(name, card_operator, ~D[2026-10-05])

    by_card = transfer.("Sklep C", card_operator, ~D[2026-11-19])

    missing =
      for %{id: "missing-invoice-" <> id} <-
            Queue.items(:company, scope, organization, ~D[2026-11-20]),
          do: id

    assert Enum.sort(missing) == Enum.sort([late, foreign, outside_ksef, by_card | earlier])
  end

  test "a currency exchange needs no invoice, while the fee of the same bank does" do
    {scope, organization, account} = company!()

    [_exchange, fee] =
      for code <- ["EXCHANGE", "CHARGE"] do
        transfer!(account, %{
          creditor_name: "Revolut",
          revolut_transaction_code: code,
          booking_date: ~D[2026-11-02]
        })
      end

    missing =
      for %{id: "missing-invoice-" <> id} <-
            Queue.items(:company, scope, organization, ~D[2026-11-20]),
          do: id

    assert missing == [fee.id]
  end

  test "a transfer without an invoice stays until it is skipped, and tells its date once its month closes" do
    {scope, organization, account} = company!()
    transfer = transfer!(account, %{creditor_name: "Example Ltd", booking_date: ~D[2026-11-30]})
    find = fn today -> item(scope, organization, today, "missing-invoice-#{transfer.id}") end

    closing = find.(~D[2026-12-10])
    assert closing
    refute closing[:date_range]

    assert %{date_range: "30.11"} = find.(~D[2026-12-11])
    assert %{date_range: "30.11.2026", decisions: [skip]} = find.(~D[2030-01-11])

    assert {:done, _message} = Decisions.take(skip, scope)
    refute find.(~D[2030-01-11])
  end

  test "a tax waits for its payment until the transfer naming its period arrives, which then waits to be confirmed" do
    {scope, organization, account} = company!()

    vat =
      seed_expected!(scope, %{
        forecast_key: "vat:2026-10",
        date: ~D[2026-11-25],
        description: "VAT za październik"
      })

    cit =
      seed_expected!(scope, %{
        forecast_key: "cit:2026-10",
        date: ~D[2026-11-18],
        description: "CIT za październik"
      })

    today = ~D[2026-11-20]

    assert %{section: :soon, action: _pay} = item(scope, organization, today, "due-tax-#{vat.id}")
    assert %{section: :today} = item(scope, organization, today, "expected-#{cit.id}")

    tax_account = "PL05101000712221234567890000"
    # Skipped in the list of transactions, as a tax has no invoice, it pays the tax all the same.
    paid =
      transfer!(account, %{
        creditor_account: tax_account,
        title: "/OKR/26M10/SFP/VAT/",
        skip_invoicing: true
      })

    transfer!(account, %{creditor_account: tax_account, title: "/OKR/26M09/SFP/CIT/"})

    refute item(scope, organization, today, "due-tax-#{vat.id}")

    assert %{decisions: [%{primary?: true}]} =
             item(scope, organization, today, "expected-match-#{vat.id}-#{paid.id}")

    assert item(scope, organization, today, "expected-#{cit.id}")

    # Told that this is not the payment, the inbox waits for it again.
    Firmowid.Core.snooze_inbox_item!("expected-match-#{vat.id}-#{paid.id}", nil, scope: scope)
    assert item(scope, organization, today, "due-tax-#{vat.id}")
  end

  test "a pro forma past its date without a payment shows, one paid asks for its invoice" do
    {scope, organization, account} = company!()
    unpaid = seed_pro_forma!(scope, "PF/1/2026", "500.00")
    paid = seed_pro_forma!(scope, "PF/2/2026", "1230.00")

    payment =
      transfer!(account, %{
        amount: "1230.00",
        debtor_name: "Acme Sp. z o.o.",
        title: "Zapłata PF/2/2026",
        booking_date: ~D[2026-11-06]
      })

    ids = ids(scope, organization, ~D[2026-11-20])
    assert "pro-forma-unpaid-#{unpaid.id}" in ids
    assert "pro-forma-paid-#{paid.id}-#{payment.id}" in ids
    refute "pro-forma-unpaid-#{paid.id}" in ids
  end

  test "an accountant sees no payout among the missing invoices, and no transfer of the next month" do
    {_scope, organization, account} = company!()
    payout_account = "PL27114020040000300201355387"

    Ash.Seed.seed!(Member, %{
      organization_id: organization.id,
      name: "Jan Kowalski",
      bank_account_number: payout_account
    })

    transfer!(account, %{
      creditor_name: "Jan Kowalski",
      creditor_account: payout_account,
      booking_date: ~D[2026-11-05]
    })

    late = transfer!(account, %{creditor_name: "Example Ltd", booking_date: ~D[2026-11-30]})
    transfer!(account, %{creditor_name: "Example Ltd", booking_date: ~D[2026-12-01]})

    accountant = user_fixture(%{role: :accountant, organization_id: organization.id})
    scope = Scope.new!(accountant, organization.id)

    assert Enum.filter(
             ids(scope, organization, ~D[2026-12-09]),
             &String.starts_with?(&1, "missing-invoice-")
           ) ==
             ["missing-invoice-#{late.id}"]
  end

  test "the end of a KSeF token shows 30 days ahead, as only a certificate renews itself" do
    {scope, organization, _account} = company!()
    # The connection status reads the real clock, so the token ends in the future.
    expires_on = Date.add(Date.utc_today(), 60)
    id = "ksef-expires-#{expires_on}"

    credential =
      Ash.Seed.seed!(Credential, %{
        organization_id: scope.tenant,
        status: :working,
        auth_type: :token,
        expires_on: expires_on
      })

    refute item(scope, organization, Date.add(expires_on, -31), id)

    assert %{section: :month, due_on: ^expires_on, action: "Przejdź na certyfikat"} =
             item(scope, organization, Date.add(expires_on, -30), id)

    # Past midnight in Poland the token's day is over, while the status still counts it in UTC.
    refute item(scope, organization, Date.add(expires_on, 1), id)

    Ash.Seed.update!(credential, %{auth_type: :certificate})
    refute item(scope, organization, Date.add(expires_on, -30), id)
  end

  test "a regular supplier's late invoice is asked about once, by the rhythm of the invoices alone" do
    {scope, organization, _account} = company!()

    invoice = fn date, nip ->
      seed_cost_invoice!(organization.id, "Acme Sp. z o.o.", date, nil, nip)
    end

    # July is missing, and the number is written in two ways.
    for month <- [5, 6, 8, 9], do: invoice.(Date.new!(2026, month, 12), "1234567890")
    invoice.(~D[2026-10-12], "PL 123-456-78-90")

    late = fn scope, organization, today ->
      Enum.filter(ids(scope, organization, today), &String.starts_with?(&1, "late-supplier-"))
    end

    assert late.(scope, organization, ~D[2026-11-16]) == []
    connect_ksef!(organization.id)

    assert late.(scope, organization, ~D[2026-11-15]) == []
    assert [id] = late.(scope, organization, ~D[2026-11-16])

    # An older invoice that comes later must not bring back a question put aside by its id.
    invoice.(~D[2026-10-14], "1234567890")
    assert late.(scope, organization, ~D[2026-12-05]) == [id]
    # A second silent month ends the cooperation.
    assert late.(scope, organization, ~D[2026-12-20]) == []

    # Customer e-mails are built from the books.
    refute Enum.any?(
             Books.items(scope, ~D[2026-12-05]),
             &String.starts_with?(&1.id, "late-supplier-")
           )

    accountant =
      Scope.new!(
        user_fixture(%{role: :accountant, organization_id: organization.id}),
        organization.id
      )

    assert late.(accountant, organization, ~D[2026-12-05]) == [id]

    {other_scope, other_organization, _account} = company!()
    connect_ksef!(other_organization.id)
    assert late.(other_scope, other_organization, ~D[2026-12-05]) == []

    invoice.(~D[2026-11-17], "1234567890")
    assert late.(scope, organization, ~D[2026-11-18]) == []
  end

  defp company! do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = Scope.new!(admin, organization_id)

    {scope, Firmowid.Core.get_organization!(organization_id, scope: scope),
     bank_account_fixture_for_organization!(organization_id)}
  end

  defp item(scope, organization, today, id),
    do: :company |> Queue.items(scope, organization, today) |> Enum.find(&(&1.id == id))

  defp ids(scope, organization, today), do: :company |> Queue.items(scope, organization, today) |> Enum.map(& &1.id)

  defp transfer!(account, attributes) do
    {title, attributes} = Map.pop(attributes, :title)
    {amount, attributes} = Map.pop(attributes, :amount, "-1230.00")
    date = Map.get(attributes, :booking_date, ~D[2026-11-19])

    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          bank_account_id: account.id,
          organization_id: account.organization_id,
          amount: Money.new!(:PLN, amount),
          remittance_information_unstructured: title,
          booking_date: date,
          value_date: date
        },
        attributes
      )
    )
  end

  defp seed_expected!(scope, attributes) do
    Ash.Seed.seed!(
      ExpectedTransaction,
      Map.merge(
        %{
          organization_id: scope.tenant,
          amount: Money.new!(:PLN, "-1200.00"),
          counterparty_name: "Urząd Skarbowy"
        },
        attributes
      )
    )
  end

  defp seed_pro_forma!(scope, number, amount) do
    Ash.Seed.seed!(ProFormaInvoice, %{
      organization_id: scope.tenant,
      number: number,
      invoice_type: :poland,
      issue_date: ~D[2026-11-02],
      due_date: ~D[2026-11-09],
      payment_method: :transfer,
      currency: "PLN",
      amount: Money.new!(:PLN, amount),
      buyer_type: :company,
      buyer_full_name: "Acme Sp. z o.o.",
      buyer_display_name: "Acme Sp. z o.o.",
      items: []
    })
  end

  defp seed_cost_invoice!(organization_id, seller, issue_date, ksef_number, seller_nip \\ nil) do
    Ash.Seed.seed!(CostInvoice, %{
      seller: seller,
      seller_nip: seller_nip,
      seller_display_name: seller,
      issue_date: issue_date,
      sale_date: issue_date,
      due_date: issue_date,
      amount: Money.new!("PLN", "-50.00"),
      payment_method: :cash,
      invoice_type: :vat,
      invoice_identifier: "FV/1",
      skip_invoicing: true,
      organization_id: organization_id,
      ksef_number: ksef_number,
      ksef_permanent_storage_date: NaiveDateTime.new!(issue_date, ~T[12:00:00])
    })
  end

  test "the count follows a change of the company's own settings, also on a page open since before it" do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    opened_with = Firmowid.Core.get_organization!(scope.tenant, scope: scope)
    today = Firmowid.LocalDate.today()
    count = CompanyQueue.count(scope, opened_with, today)

    opened_with
    |> Ash.Changeset.for_update(:update, %{is_vat_payer: true}, scope: scope)
    |> Ash.Changeset.force_change_attribute(:nip_status, :closed)
    |> Ash.update!()

    assert CompanyQueue.count(scope, opened_with, today) == count + 1
  end
end
