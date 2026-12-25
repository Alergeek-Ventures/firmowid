defmodule FirmowidWeb.Inbox.Utilities.QueueTest do
  @moduledoc false
  use Firmowid.DataCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures

  alias Firmowid.Blobs.Blob
  alias Firmowid.Core.Member
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.CostInvoiceTransaction
  alias Firmowid.Invoicing.ProFormaInvoice
  alias Firmowid.Payroll.UserEmploymentContract
  alias Firmowid.Payroll.UserSalary
  alias Firmowid.Scope
  alias Firmowid.Timetracker.LeaveRequest
  alias FirmowidWeb.Inbox.Utilities.CompanyQueue
  alias FirmowidWeb.Inbox.Utilities.Queue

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
    for name <- ["Sklep A", "Sklep B"], do: transfer.(name, card_operator, ~D[2026-10-05])
    by_card = transfer.("Sklep C", card_operator, ~D[2026-11-19])

    missing =
      for %{id: "missing-invoice-" <> id} <-
            Queue.items(:company, scope, organization, ~D[2026-11-20]),
          do: id

    assert Enum.sort(missing) == Enum.sort([late, foreign, outside_ksef, by_card])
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

  test "a mandate contract below the minimum rate of 2027 comes a week before it applies" do
    {scope, organization, _account} = company!()

    low = seed_rate!(scope, :uz, "31.40")
    at_minimum = seed_rate!(scope, :uz, "32.30")
    b2b = seed_rate!(scope, :b2b, "31.40")
    unset = seed_rate!(scope, :uz, "0")
    estimated = seed_rate!(scope, :uz, "31.40", false)
    id = "minimum-rate-#{low.id}-2027-01-01"

    refute item(scope, organization, ~D[2026-12-24], id)

    assert %{section: :soon, due_on: ~D[2027-01-01]} =
             item(scope, organization, ~D[2026-12-25], id)

    for member <- [at_minimum, b2b, unset, estimated] do
      refute item(scope, organization, ~D[2026-12-25], "minimum-rate-#{member.id}-2027-01-01")
    end

    # A rate still to come leaves the one in force overdue, and one from the first day settles it.
    seed_salary!(scope, low, "32.00", ~U[2027-02-05 00:00:00Z])

    assert %{section: :today, due_on: ~D[2027-01-01]} =
             item(scope, organization, ~D[2027-02-01], id)

    seed_salary!(scope, low, "32.30", ~U[2027-01-01 00:00:00Z])
    refute item(scope, organization, ~D[2026-12-25], id)
  end

  defp seed_rate!(scope, contract_type, hourly_rate, confirmed? \\ true) do
    member = user_fixture(%{organization_id: scope.tenant}).member

    blob =
      Ash.Seed.seed!(Blob, %{
        blob_path: "#{scope.tenant}/#{member.id}.pdf",
        blob_checksum: member.id,
        original_filename: "contract.pdf",
        organization_id: scope.tenant
      })

    contract =
      Ash.Seed.seed!(UserEmploymentContract, %{
        member_id: member.id,
        organization_id: scope.tenant,
        blob_id: blob.id,
        contract_type: contract_type,
        salary: Money.new!(:PLN, "5000"),
        starts_at: ~D[2026-01-01],
        status: :active,
        hourly_rate_confirmed: confirmed?
      })

    seed_salary!(scope, member, hourly_rate, ~U[2026-01-01 00:00:00Z], contract.id)
    member
  end

  defp seed_salary!(scope, member, hourly_rate, starts_at, contract_id \\ nil) do
    Ash.Seed.seed!(UserSalary, %{
      member_id: member.id,
      organization_id: scope.tenant,
      hourly_rate: Decimal.new(hourly_rate),
      starts_at: starts_at,
      employment_contract_id: contract_id
    })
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

  defp seed_cost_invoice!(organization_id, seller, issue_date, ksef_number) do
    Ash.Seed.seed!(CostInvoice, %{
      seller: seller,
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
