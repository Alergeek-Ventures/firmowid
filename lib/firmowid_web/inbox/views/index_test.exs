defmodule FirmowidWeb.Inbox.Views.IndexTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Core
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.Taxes
  alias Firmowid.Timetracker
  alias FirmowidWeb.Inbox.Utilities.Decisions

  test "an admin without KSeF lands on the inbox, which leads to the KSeF settings", %{conn: conn} do
    admin = admin_fixture()
    conn = log_in_user(conn, admin)

    assert {:error, {:live_redirect, %{to: "/skrzynka"}}} = live(conn, ~p"/fakturowanie")

    {:ok, view, _html} = live(conn, ~p"/skrzynka")
    open_item(view, "ksef-disconnected")
    assert has_element?(view, "#item-ksef-disconnected", "nie wystawisz faktur dla firm")
    assert has_element?(view, ~s(#item-ksef-disconnected a[href="/ustawienia/ksef"]))
  end

  test "only a member who sees an item puts it aside or brings it back, also from a toast", %{
    conn: conn
  } do
    admin = admin_fixture()

    employee =
      user_in_org_fixture(admin.member.organization_id, %{name: "Jan Kowalski", role: :employee})

    {:ok, employee_view, _html} = conn |> log_in_user(employee) |> live(~p"/skrzynka")

    # The company's KSeF item is not in the employee's queue, so its toast events do nothing.
    render_hook(employee_view, "undo_item", %{"id" => "ksef-disconnected", "days" => "30"})
    {:ok, admin_view, _html} = build_conn() |> log_in_user(admin) |> live(~p"/skrzynka")
    assert has_element?(admin_view, "#item-ksef-disconnected")

    # The admin removes it for good, switches to their own layer and undoes the removal from
    # the toast, so it is put aside again.
    render_hook(admin_view, "snooze_item", %{"id" => "ksef-disconnected", "days" => "30"})
    render_hook(admin_view, "remove_item", %{"id" => "ksef-disconnected"})
    render_patch(admin_view, ~p"/skrzynka?warstwa=ty")
    render_hook(admin_view, "undo_item", %{"id" => "ksef-disconnected", "days" => "30"})
    render_patch(admin_view, ~p"/skrzynka")
    refute has_element?(admin_view, "#item-ksef-disconnected")
    assert has_element?(admin_view, "#inbox-put-aside-toggle")

    render_hook(employee_view, "restore_item", %{"id" => "ksef-disconnected"})
    {:ok, admin_view, _html} = build_conn() |> log_in_user(admin) |> live(~p"/skrzynka")
    refute has_element?(admin_view, "#item-ksef-disconnected")
  end

  test "a pending leave request leads the admin to the employee's leaves", %{conn: conn} do
    admin = admin_fixture(%{plan: :przedsiebiorca})
    employee = user_in_org_fixture(admin.member.organization_id, %{name: "Jan Kowalski"})

    request =
      Timetracker.create_leave_request!(
        %{
          starts_on: Date.add(Date.utc_today(), 10),
          ends_on: Date.add(Date.utc_today(), 12),
          reason: :rest
        },
        scope: %Scope{actor: employee, tenant: employee.member.organization_id}
      )

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")
    open_item(view, "leave-#{request.id}")

    assert {:ok, leaves_view, _html} =
             view
             |> element("#item-leave-#{request.id} a")
             |> render_click()
             |> follow_redirect(conn |> recycle() |> log_in_user(admin))

    assert render(leaves_view) =~ "Jan Kowalski"
  end

  test "an overdue cost invoice shows the amount and term after its corrections", %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    today = "Europe/Warsaw" |> DateTime.now!() |> DateTime.to_date()
    days_ago = &Date.add(today, -&1)

    plain = seed_cost_invoice!(organization_id, "FV/A", days_ago.(20), "-100.00")

    # A correction without a payment term leaves the corrected invoice's term in force.
    one = seed_cost_invoice!(organization_id, "FV/B", days_ago.(30), "-2000.00")
    seed_correction!(one, "KOR/B1", days_ago.(10), nil, "500.00")

    # The latest correction that states a term sets it; every correction counts in the amount.
    two = seed_cost_invoice!(organization_id, "FV/C", days_ago.(40), "-1000.00")
    seed_correction!(two, "KOR/C1", days_ago.(35), days_ago.(25), "0.00")
    seed_correction!(two, "KOR/C2", days_ago.(5), nil, "150.00")

    # A correction that moves the term past today takes the invoice off the overdue list.
    moved = seed_cost_invoice!(organization_id, "FV/D", days_ago.(15), "-300.00")
    seed_correction!(moved, "KOR/D1", days_ago.(16), Date.add(today, 10), "0.00")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")

    assert overdue_item(view, plain) =~ ~r/FV\/A.*100,00.*#{date(days_ago.(20))}/s
    refute overdue_item(view, plain) =~ "KOR"

    assert overdue_item(view, one) =~ ~r/FV\/B.*KOR\/B1.*1\s500,00.*#{date(days_ago.(30))}/su

    assert overdue_item(view, two) =~ ~r/FV\/C.*KOR\/C2.*850,00.*#{date(days_ago.(25))}/s
    refute overdue_item(view, two) =~ "KOR/C1"

    refute has_element?(view, "#item-overdue-cost-#{moved.id}")
  end

  test "an invoice with another account than the seller's earlier ones warns in its row and before the account",
       %{conn: conn} do
    admin = admin_fixture()
    today = "Europe/Warsaw" |> DateTime.now!() |> DateTime.to_date()

    [_known, changed] =
      for {number, days, account} <- [
            {"FV/OLD", 40, "61109010140000071219812874"},
            {"FV/NEW", 10, "50102013300000210201234567"}
          ] do
        seed_cost_invoice!(
          admin.member.organization_id,
          number,
          Date.add(today, -days),
          "-100.00",
          %{
            seller_nip: "1234563218",
            account_number: account
          }
        )
      end

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")
    assert has_element?(view, "#item-overdue-cost-#{changed.id}-account-badge")

    assert [_row, warned] =
             view
             |> overdue_item(changed)
             |> String.split("overdue-cost-#{changed.id}-account-warning")

    assert warned =~ "data-copy-text=\"50102013300000210201234567\""
    refute warned =~ "Firmowid sam dopasuje"
  end

  test "an overdue invoice's recommended payment is confirmed from its row, unless taken meanwhile",
       %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = %Scope{actor: admin, tenant: organization_id}
    today = "Europe/Warsaw" |> DateTime.now!() |> DateTime.to_date()
    invoice = seed_cost_invoice!(organization_id, "FV/7/2026", Date.add(today, -10), "-1230.00")
    other = seed_cost_invoice!(organization_id, "FV/8/2026", Date.add(today, -10), "-1230.00")

    transaction =
      Ash.Seed.seed!(Transaction, %{
        bank_account_id: bank_account_fixture_for_organization!(organization_id).id,
        organization_id: organization_id,
        amount: Money.new!(:PLN, "-1230.00"),
        creditor_name: "Acme Sp. z o.o.",
        remittance_information_unstructured: "Zapłata za FV/7/2026",
        booking_date: Date.add(today, -11),
        value_date: Date.add(today, -11)
      })

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, ~p"/skrzynka")
    item_id = "overdue-cost-#{invoice.id}-#{transaction.id}"
    confirm = %{"id" => item_id, "decision" => "confirm_match"}
    assert has_element?(view, "#item-#{item_id} button", "Zatwierdź")

    # Another invoice takes the payment after the inbox showed it: confirming leaves it there.
    Invoicing.connect_cost_invoice_transactions!(other, [transaction.id], scope: scope)
    render_click(view, "decide_item", confirm)
    assert transactions_of(invoice, scope) == []

    Invoicing.disconnect_cost_invoice_transactions!(other, [transaction.id], scope: scope)
    {:ok, view, _html} = live(conn, ~p"/skrzynka")
    render_click(view, "decide_item", confirm)

    assert transactions_of(invoice, scope) == [transaction.id]
    refute has_element?(view, "#item-#{item_id}")
  end

  test "many costs that arrived overdue bring an offer to ask the assistant, until it is removed",
       %{conn: conn} do
    admin = admin_fixture(%{plan: :przedsiebiorca})
    organization_id = admin.member.organization_id
    today = Firmowid.LocalDate.today()
    offer = "arrived-late-#{today}"
    conn = log_in_user(conn, admin)

    # Two weeks overdue still counts as fresh.
    seed_cost_invoice!(organization_id, "FV/FRESH", Date.add(today, -14), -100)
    for n <- 1..4, do: seed_arrived_late!(organization_id, "FV/#{n}", ~U[2026-01-10 12:00:00Z])

    {:ok, view, _html} = live(conn, ~p"/skrzynka")
    refute has_element?(view, "[id^='item-arrived-late-']")

    newest = seed_cost_invoice!(organization_id, "FV/5", Date.add(today, -30), -100)
    {:ok, view, _html} = live(conn, ~p"/skrzynka")
    assert has_element?(view, "#item-#{offer}", "5 starych kosztów po terminie")
    assert has_element?(view, "#item-#{offer}-ask", "Zapytaj")

    render_hook(view, "snooze_item", %{"id" => offer, "days" => "30"})
    render_hook(view, "remove_item", %{"id" => offer})
    refute has_element?(view, "#item-#{offer}")

    # Without the last to arrive, those that came before it do not bring the offer back.
    seed_arrived_late!(organization_id, "FV/6", ~U[2026-01-10 12:00:00Z])
    render_hook(view, "snooze_item", %{"id" => "overdue-cost-#{newest.id}", "days" => "30"})
    refute has_element?(view, "#item-overdue-cost-#{newest.id}")
    refute has_element?(view, "[id^='item-arrived-late-']")
  end

  test "a tax's transfer is confirmed from its row", %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    today = "Europe/Warsaw" |> DateTime.now!() |> DateTime.to_date()
    period = Date.shift(today, month: -1)

    expected =
      Ash.Seed.seed!(ExpectedTransaction, %{
        organization_id: organization_id,
        forecast_key: Calendar.strftime(period, "vat:%Y-%m"),
        date: today,
        amount: Money.new!(:PLN, "-1200.00"),
        description: "VAT",
        counterparty_name: "Urząd Skarbowy"
      })

    transaction =
      Ash.Seed.seed!(Transaction, %{
        bank_account_id: bank_account_fixture_for_organization!(organization_id).id,
        organization_id: organization_id,
        amount: Money.new!(:PLN, "-1230.00"),
        creditor_name: "Urząd Skarbowy",
        creditor_account: "PL05101000712221234567890000",
        remittance_information_unstructured: Calendar.strftime(period, "/OKR/%yM%m/SFP/VAT/"),
        booking_date: today,
        value_date: today
      })

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")
    item_id = "expected-match-#{expected.id}-#{transaction.id}"
    assert has_element?(view, "#item-#{item_id} button", "Zatwierdź")

    render_click(view, "decide_item", %{"id" => item_id, "decision" => "confirm_expected_payment"})

    refute has_element?(view, "#item-#{item_id}")
    refute has_element?(view, "#item-due-tax-#{expected.id}")

    assert %{is_fulfilled: true} =
             Ash.load!(expected, :is_fulfilled, scope: %Scope{actor: admin, tenant: organization_id})
  end

  test "last year's taxes are kept for this year from the row, unless saved meanwhile", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = tax_scope(admin, :sole_proprietorship)
    year = LocalDate.today().year
    item_id = "tax-profile-#{year}-missing"

    Taxes.create_tax_year!(
      %{
        year: year - 1,
        vat_period: :quarterly,
        accident_insurance_rate: "0.93",
        partners: [owner(admin, :full)]
      },
      scope: scope
    )

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")
    assert has_element?(view, "#item-#{item_id} button", "#{year - 1}")

    render_click(view, "decide_item", %{"id" => item_id, "decision" => "repeat_tax_year"})
    refute has_element?(view, "#item-#{item_id}")

    saved = Taxes.get_tax_year!(year, scope: scope, load: [:partners])
    assert saved.vat_period == :quarterly
    assert Decimal.equal?(saved.accident_insurance_rate, "0.93")

    assert [%{income_tax: :lump_sum, social_insurance: :full, voluntary_sickness: true} = partner] =
             saved.partners

    assert partner.member_id == admin.member.id
    assert Decimal.equal?(partner.lump_sum_rate, "8.5")

    # A click on a page that still shows the item leaves what was saved in the card since.
    Taxes.update_tax_year!(
      saved,
      %{vat_period: :monthly, partners: [owner(admin, :full)]},
      scope: scope
    )

    assert {:settled, _message} =
             Decisions.take(%{action: :repeat_tax_year, record_id: "#{year - 1}"}, scope)

    assert Taxes.get_tax_year!(year, scope: scope).vat_period == :monthly
  end

  test "taxes that may not hold for this year lead to the card only", %{conn: conn} do
    admin = admin_fixture()
    scope = tax_scope(admin, :sole_proprietorship)
    year = LocalDate.today().year

    tax_year =
      Taxes.create_tax_year!(
        %{year: year - 1, vat_period: :monthly, partners: [owner(admin, :preferential)]},
        scope: scope
      )

    keep_button? = fn ->
      {:ok, view, _html} = conn |> recycle() |> log_in_user(admin) |> live(~p"/skrzynka")
      assert has_element?(view, "#item-tax-profile-#{year}-missing")
      has_element?(view, "#item-tax-profile-#{year}-missing-repeat_tax_year")
    end

    # The relief may have ended.
    refute keep_button?.()

    assert {:error, :not_repeatable} =
             Decisions.take(%{action: :repeat_tax_year, record_id: "#{year - 1}"}, scope)

    Taxes.update_tax_year!(
      tax_year,
      %{vat_period: :monthly, partners: [owner(admin, :full)]},
      scope: scope
    )

    assert keep_button?.()

    # A transfer that came since says that VAT is settled quarterly.
    transfer =
      Ash.Seed.seed!(Transaction, %{
        bank_account_id: bank_account_fixture_for_organization!(scope.tenant).id,
        organization_id: scope.tenant,
        amount: Money.new!(:PLN, "-1230.00"),
        creditor_name: "Urząd Skarbowy",
        creditor_account: "PL05101000712221234567890000",
        remittance_information_unstructured: "/OKR/#{rem(year, 100)}K01/SFP/VAT/",
        booking_date: LocalDate.today(),
        value_date: LocalDate.today(),
        inserted_at: DateTime.shift(DateTime.utc_now(), minute: 1)
      })

    refute keep_button?.()

    Ash.Seed.update!(transfer, %{
      remittance_information_unstructured: "/OKR/#{rem(year, 100)}M01/SFP/VAT/"
    })

    assert keep_button?.()

    # The company has changed its legal form.
    tax_scope(admin, :limited_company)
    refute keep_button?.()

    assert {:error, :not_repeatable} =
             Decisions.take(%{action: :repeat_tax_year, record_id: "#{year - 1}"}, scope)

    assert Taxes.get_tax_year!(year, scope: scope, not_found_error?: false) == nil
  end

  test "a limited company keeps its CIT settings for this year", %{conn: conn} do
    admin = admin_fixture()
    scope = tax_scope(admin, :limited_company)
    year = LocalDate.today().year

    Taxes.create_tax_year!(
      %{year: year - 1, vat_period: :monthly, cit_rate: :reduced, cit_advances: :quarterly},
      scope: scope
    )

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")

    render_click(view, "decide_item", %{
      "id" => "tax-profile-#{year}-missing",
      "decision" => "repeat_tax_year"
    })

    assert %{vat_period: :monthly, cit_rate: :reduced, cit_advances: :quarterly, partners: []} =
             Taxes.get_tax_year!(year, scope: scope, load: [:partners])
  end

  defp tax_scope(admin, legal_form) do
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}

    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Core.update_organization!(%{legal_form: legal_form, is_vat_payer: true}, scope: scope)

    scope
  end

  defp owner(admin, social_insurance) do
    %{
      member_id: admin.member.id,
      profit_share: 100,
      income_tax: :lump_sum,
      lump_sum_rate: "8.5",
      pit_advances: :monthly,
      social_insurance: social_insurance,
      voluntary_sickness: true
    }
  end

  defp transactions_of(invoice, scope) do
    invoice
    |> Ash.load!(:transactions, scope: scope)
    |> Map.fetch!(:transactions)
    |> Enum.map(& &1.id)
  end

  defp overdue_item(view, invoice) do
    if !has_element?(view, "#item-overdue-cost-#{invoice.id}-panel"),
      do: open_item(view, "overdue-cost-#{invoice.id}")

    view |> element("#item-overdue-cost-#{invoice.id}") |> render()
  end

  defp open_item(view, id), do: view |> element("#item-#{id}-toggle") |> render_click()

  defp date(date), do: Regex.escape(Calendar.strftime(date, "%d.%m.%Y"))

  defp seed_cost_invoice!(organization_id, number, due_date, amount, overrides \\ %{}) do
    attributes = %{
      seller: "Acme Sp. z o.o.",
      seller_display_name: "Acme",
      issue_date: Date.add(due_date, -14),
      sale_date: Date.add(due_date, -14),
      due_date: due_date,
      amount: Money.new!("PLN", amount),
      payment_method: :bank_transfer,
      invoice_type: :vat,
      invoice_identifier: number,
      skip_invoicing: false,
      organization_id: organization_id,
      ksef_number: "KSEF-#{number}-#{System.unique_integer([:positive])}",
      ksef_permanent_storage_date: NaiveDateTime.new!(Date.add(due_date, -14), ~T[12:00:00])
    }

    Ash.Seed.seed!(CostInvoice, Map.merge(attributes, overrides))
  end

  defp seed_arrived_late!(organization_id, number, arrived_at) do
    organization_id
    |> seed_cost_invoice!(number, ~D[2026-01-05], -100)
    |> Ash.Seed.update!(%{inserted_at: arrived_at})
  end

  defp seed_correction!(original, number, issue_date, due_date, amount) do
    Ash.Seed.seed!(CostInvoice, %{
      seller: original.seller,
      seller_display_name: original.seller_display_name,
      issue_date: issue_date,
      sale_date: issue_date,
      due_date: due_date,
      amount: Money.new!("PLN", amount),
      invoice_type: :kor,
      invoice_identifier: number,
      original_invoice_ksef_number: original.ksef_number,
      skip_invoicing: false,
      organization_id: original.organization_id,
      ksef_number: "KSEF-#{number}-#{System.unique_integer([:positive])}",
      ksef_permanent_storage_date: NaiveDateTime.new!(issue_date, ~T[12:00:00])
    })
  end
end
