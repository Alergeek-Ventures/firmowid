defmodule FirmowidWeb.Inbox.Views.IndexTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Firmowid.InvoicingFixtures

  import Firmowid.Test.Support.SalesInvoiceEmailTestHelpers,
    only: [base_invoice_attrs: 0, base_item_attrs: 1]

  import Phoenix.LiveViewTest

  alias Ash.Error.Forbidden
  alias Firmowid.Blobs
  alias Firmowid.Blobs.Blob
  alias Firmowid.Core
  alias Firmowid.Core.UserRole
  alias Firmowid.Finances.ExpectedTransaction
  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.Matching.Refusals
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias Firmowid.SystemActor
  alias Firmowid.Taxes
  alias Firmowid.Timetracker
  alias FirmowidWeb.Inbox.Utilities.Decisions
  alias FirmowidWeb.Inbox.Utilities.Queue.Item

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

  test "a regular client's due invoice is prepared, put off or left out from its row", %{
    conn: conn
  } do
    admin = admin_fixture()
    scope = Scope.new!(admin, admin.member.organization_id)
    this_month = Date.beginning_of_month(LocalDate.today())

    [last | _] =
      for back <- 1..3 do
        date = Date.shift(this_month, month: -back)

        seed_sales_invoice!(
          Map.merge(base_invoice_attrs(), %{
            invoice_number: "FV/#{back}",
            buyer_type: :company,
            buyer_id: "1234567890",
            buyer_country: "PL",
            sale_date: date,
            issue_date: date,
            due_date: date,
            skip_invoicing: true,
            sales_invoice_items: [base_item_attrs(%{name: "Hosting"})]
          }),
          scope: scope
        )
      end

    item = "#item-monthly-invoice-#{last.id}-#{this_month}"
    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")
    open_item(view, "monthly-invoice-#{last.id}-#{this_month}")

    assert has_element?(
             view,
             ~s(#{item} a[href*="skopiuj=#{last.id}"][href*="data_sprzedazy=#{this_month}"])
           )

    # The buttons fold the row away in the browser first, which then sends these events.
    id = "monthly-invoice-#{last.id}-#{this_month}"
    assert has_element?(view, "#{item} button", "Nie będzie faktury")
    assert has_element?(view, "#{item} button", "Odłóż")

    render_hook(view, "snooze_item", %{"id" => id, "days" => "7"})
    refute has_element?(view, item)
    view |> element("#inbox-put-aside-toggle") |> render_click()
    view |> element("#put-aside-#{id}-restore") |> render_click()
    assert has_element?(view, item)

    render_hook(view, "snooze_item", %{"id" => id})
    refute has_element?(view, item)
    render_hook(view, "undo_item", %{"id" => id})
    assert has_element?(view, item)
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

  test "a seller's refund of a paid invoice is confirmed from its row, once", %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = %Scope{actor: admin, tenant: organization_id}
    booked_on = Date.add(LocalDate.today(), -5)

    invoice =
      seed_cost_invoice!(organization_id, "FV 12/2026", Date.add(booked_on, -30), "-1000.00")

    payment = seed_payment!(organization_id, 36, "-1000.00")
    Invoicing.connect_cost_invoice_transactions!(invoice, [payment.id], scope: scope)
    seed_correction!(invoice, "KOR 3/2026", Date.add(booked_on, -5), nil, "200.00")

    refund = seed_refund!(organization_id, booked_on)

    second =
      seed_refund!(organization_id, booked_on, %{remittance_information_unstructured: "Zwrot"})

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")
    item_id = Refusals.inbox_id(invoice, refund)
    open_item(view, item_id)
    row = view |> element("#item-#{item_id}") |> render()

    assert row =~ ~r/KOR 3\/2026.*\+200,00/s

    assert row
           |> LazyHTML.from_fragment()
           |> LazyHTML.text() =~
             Gettext.gettext(Firmowid.Gettext, "Seller's refund matches %{number}", number: "KOR 3/2026")

    assert row =~ "Acme Sp. z o.o."
    refute row =~ "Firmowid Sp. z o.o."

    render_click(view, "decide_item", %{"id" => item_id, "decision" => "confirm_match"})
    assert Enum.sort(transactions_of(invoice, scope)) == Enum.sort([payment.id, refund.id])
    refute has_element?(view, "#item-#{item_id}")

    # Nothing is owed any more, so another transfer of a page opened earlier stays free.
    confirm = %{action: :confirm_match, record_id: "cost:#{invoice.id}:#{second.id}"}
    assert {:settled, _message} = Decisions.take(confirm, scope)
    assert length(transactions_of(invoice, scope)) == 2
  end

  test "a refund row that no longer holds, or never did, links nothing" do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = %Scope{actor: admin, tenant: organization_id}
    booked_on = Date.add(LocalDate.today(), -5)

    invoice =
      seed_cost_invoice!(organization_id, "FV 12/2026", Date.add(booked_on, -30), "-1000.00")

    payment = seed_payment!(organization_id, 36, "-1000.00")
    Invoicing.connect_cost_invoice_transactions!(invoice, [payment.id], scope: scope)
    seed_correction!(invoice, "KOR 3/2026", Date.add(booked_on, -5), nil, "200.00")

    confirm = fn transfer ->
      confirm = %{action: :confirm_match, record_id: "cost:#{invoice.id}:#{transfer.id}"}
      {result, _message} = Decisions.take(confirm, scope)
      result
    end

    for attrs <- [
          %{amount: Money.new!(:PLN, "500.00")},
          %{debtor_name: "Piekarnia Wzór", remittance_information_unstructured: "Zwrot"},
          %{amount: Money.new!(:PLN, "-200.00"), creditor_name: "Acme Sp. z o.o."},
          %{booking_date: Date.add(booked_on, -60)}
        ],
        do: assert(confirm.(seed_refund!(organization_id, booked_on, attrs)) == :settled)

    refund = seed_refund!(organization_id, booked_on)
    Ash.Seed.update!(invoice, %{skip_invoicing: true})
    assert confirm.(refund) == :settled
    Ash.Seed.update!(%{invoice | skip_invoicing: true}, %{skip_invoicing: false})

    refused = seed_refund!(organization_id, booked_on)
    Core.snooze_inbox_item!(Refusals.inbox_id(invoice, refused), nil, scope: scope)
    assert confirm.(refused) == :settled

    assert transactions_of(invoice, scope) == [payment.id]
    assert confirm.(refund) == :done
  end

  test "two equal invoices and their two payments are two proposals", %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    [older, newer] = seed_equal_costs!(organization_id, 40, "-1230.00")
    [first, second] = seed_equal_payments!(organization_id, 41, "-1230.00")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")

    assert proposed?(view, older, first)
    assert proposed?(view, newer, second)

    for invoice <- [older, newer], do: refute(to_pay?(view, invoice))
    for transfer <- [first, second], do: refute(misses_invoice?(view, transfer))
  end

  test "a refused proposal swaps the payments instead of leaving one invoice unpaid", %{
    conn: conn
  } do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    [older, newer] = seed_equal_costs!(organization_id, 40, "-1230.00")
    [first, second] = seed_equal_payments!(organization_id, 41, "-1230.00")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")
    render_click(view, "snooze_item", %{"id" => Refusals.overdue_inbox_id(newer, second)})

    assert proposed?(view, older, second)
    assert proposed?(view, newer, first)

    for invoice <- [older, newer], do: refute(to_pay?(view, invoice))
    for transfer <- [first, second], do: refute(misses_invoice?(view, transfer))
  end

  test "a monthly fee paid a month late is proposed for its own month", %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    today = LocalDate.today()

    # The first payment comes a day before the second invoice is due, so it fits that one best.
    [earlier, later] =
      for {number, days} <- [{"FV/1", 100}, {"FV/2", 70}],
          do: seed_cost_invoice!(organization_id, number, Date.add(today, -days), "-1230.00")

    [first, second] =
      for days <- [71, 42], do: seed_payment!(organization_id, days, "-1230.00")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")

    assert proposed?(view, earlier, first)
    assert proposed?(view, later, second)
  end

  test "a payment too many or too few leaves the rest in its own row", %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    today = LocalDate.today()

    invoice = seed_cost_invoice!(organization_id, "FV/1", Date.add(today, -40), "-1230.00")
    [first, second] = seed_equal_payments!(organization_id, 41, "-1230.00")

    beta = %{seller: "Beta Drukarnia", seller_display_name: "Beta Drukarnia"}
    [older, newer] = seed_equal_costs!(organization_id, 40, "-400.00", beta)
    transfer = seed_payment!(organization_id, 41, "-400.00", "Beta Drukarnia")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")

    assert proposed?(view, invoice, first)
    assert misses_invoice?(view, second)
    refute misses_invoice?(view, first)

    assert proposed?(view, older, transfer)
    assert to_pay?(view, newer)
    refute to_pay?(view, older)
  end

  test "an unpaid invoice is skipped from its row and brought back from the toast, unless paid meanwhile",
       %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = %Scope{actor: admin, tenant: organization_id}
    employee = user_in_org_fixture(organization_id, %{role: :employee})
    today = "Europe/Warsaw" |> DateTime.now!() |> DateTime.to_date()
    cost = seed_cost_invoice!(organization_id, "FV/1/2026", Date.add(today, -3), "-246.00")

    sales =
      seed_sales_invoice!(
        %{
          invoice_number: "FV/2/2026",
          buyer_full_name: "Acme Sp. z o.o.",
          buyer_display_name: "Acme",
          seller_display_name: "Our Company",
          sale_date: Date.add(today, -20),
          issue_date: Date.add(today, -20),
          due_date: Date.add(today, -3),
          payment_method: :transfer,
          currency: "PLN",
          buyer_type: :company,
          sales_invoice_items: [
            %{name: "Service", quantity: 1, unit: "pcs", unit_price: Decimal.new("100.00")}
          ]
        },
        scope: scope
      )

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")

    for {item_id, id, decision, get} <- [
          {"overdue-cost-#{cost.id}", cost.id, "skip_cost_invoice", &Invoicing.get_cost_invoice!/2},
          {"overdue-sales-#{sales.id}", sales.id, "skip_sales_invoice", &Invoicing.get_sales_invoice!/2}
        ] do
      open_item(view, item_id)
      assert has_element?(view, "#item-#{item_id}-panel button", "Pomiń")

      render_click(view, "decide_item", %{"id" => item_id, "decision" => decision})
      refute has_element?(view, "#item-#{item_id}")
      assert get.(id, scope: scope).skip_invoicing

      assert_raise Forbidden, fn ->
        Decisions.undo(decision, id, %Scope{actor: employee, tenant: organization_id})
      end

      render_click(view, "undo_item", %{"decision" => decision, "record_id" => id})
      assert has_element?(view, "#item-#{item_id}")
      refute get.(id, scope: scope).skip_invoicing
    end

    # Its transfer is matched after the inbox showed it: skipping leaves it paid.
    transaction =
      Ash.Seed.seed!(Transaction, %{
        bank_account_id: bank_account_fixture_for_organization!(organization_id).id,
        organization_id: organization_id,
        amount: Money.new!(:PLN, "-246.00"),
        creditor_name: "Acme Sp. z o.o.",
        booking_date: today,
        value_date: today
      })

    Invoicing.connect_cost_invoice_transactions!(cost, [transaction.id], scope: scope)

    assert {:settled, _message} =
             Decisions.take(%{action: :skip_cost_invoice, record_id: cost.id}, scope)

    refute Invoicing.get_cost_invoice!(cost.id, scope: scope).skip_invoicing
  end

  test "an overdue sales invoice's opened row gives a reminder for the client, until the invoice is paid",
       %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    today = LocalDate.today()

    invoice =
      Ash.Seed.seed!(
        SalesInvoice,
        Map.merge(base_invoice_attrs(), %{
          organization_id: organization_id,
          buyer_country: "PL",
          currency: "PLN",
          sales_invoice_items: [base_item_attrs(%{organization_id: organization_id})],
          issue_date: Date.add(today, -20),
          due_date: Date.add(today, -6)
        })
      )

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")
    item_id = "overdue-sales-#{invoice.id}"
    view |> element("#item-#{item_id}-toggle") |> render_click()
    assert has_element?(view, "#item-#{item_id}-reminder")

    render_hook(view, "copy_reminder", %{"id" => item_id})
    assert_reply(view, %{text: text})
    assert text =~ "Tytuł przelewu: #{invoice.invoice_number}"
    assert has_element?(view, "#item-#{item_id}")

    # Skipped as paid elsewhere since the page showed it.
    Ash.Seed.update!(invoice, %{skip_invoicing: true})
    render_hook(view, "copy_reminder", %{"id" => item_id})
    assert_reply(view, reply)
    assert reply == %{}
    refute has_element?(view, "#item-#{item_id}")
  end

  test "the invoice of a transfer is added in its row, which asks about one that did not match by itself",
       %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = %Scope{actor: admin, tenant: organization_id}
    booked_on = Date.shift(LocalDate.today(), month: -2)

    transaction =
      Ash.Seed.seed!(Transaction, %{
        bank_account_id: bank_account_fixture_for_organization!(organization_id).id,
        organization_id: organization_id,
        amount: Money.new!(:PLN, "-420.00"),
        creditor_name: "Sklep Foto Przykład",
        booking_date: booked_on,
        value_date: booked_on
      })

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")
    item = "#item-missing-invoice-#{transaction.id}"
    open_item(view, "earlier-missing-invoices")
    open_item(view, "missing-invoice-#{transaction.id}")
    assert has_element?(view, "#{item}-upload", "Dodaj fakturę")

    # The reading only waits in the queue here. Oban takes the testing mode from the process that
    # queues the job, the page's, and from the ones that called it.
    :sys.replace_state(view.pid, fn state ->
      Process.put(:oban_testing, :manual)
      state
    end)

    file = %{
      name: "faktura.pdf",
      type: "application/pdf",
      content: String.pad_trailing("%PDF-1.4 #{System.unique_integer()}", 100)
    }

    form = "#inbox-add-invoice"
    view |> element("#{item}-upload") |> render_click()
    input = file_input(view, form, :transfer_invoice, [file])
    view |> form(form) |> render_change(input)

    # The file is sent also after its row was closed.
    render_upload(input, file.name, 40)
    render_click(view, "toggle_item", %{"id" => "missing-invoice-#{transaction.id}"})
    open_item(view, "missing-invoice-#{transaction.id}")
    Oban.Testing.with_testing_mode(:manual, fn -> render_upload(input, file.name, 60) end)
    assert has_element?(view, "#{item} [role=status]")
    refute has_element?(view, "#{item}-upload")

    assert [%{processing_metadata: %{"transaction_id" => added_to}} = blob] =
             Blob.list_processing!(:cost_invoice, nil, scope: scope)

    assert added_to == transaction.id

    invoice =
      seed_cost_invoice!(organization_id, "FV/9/2026", booked_on, "-300.00", %{blob_id: blob.id})

    processor = [
      scope: %Scope{
        actor: %SystemActor{org_id: organization_id, role: :document_blob_processor},
        tenant: organization_id
      }
    ]

    blob |> Blob.mark_processing!(processor) |> Blob.mark_processing_succeeded!(processor)

    assert has_element?(view, item, "Faktura FV/9/2026")
    assert has_element?(view, "#{item}-panel button", "Połącz")
    assert transactions_of(invoice, scope) == []

    render_click(view, "decide_item", %{
      "id" => "missing-invoice-#{transaction.id}",
      "decision" => "confirm_match"
    })

    assert transactions_of(invoice, scope) == [transaction.id]
    refute has_element?(view, item)
  end

  test "transfers of earlier months without an invoice are one item, settled one by one or put aside together",
       %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    account = bank_account_fixture_for_organization!(organization_id)
    closed = Item.closing_month(LocalDate.today())

    transfer = fn name, day ->
      Ash.Seed.seed!(Transaction, %{
        bank_account_id: account.id,
        organization_id: organization_id,
        amount: Money.new!(:PLN, "-100.00"),
        creditor_name: name,
        booking_date: day,
        value_date: day
      })
    end

    # Abroad, so that no invoice is awaited from KSeF.
    closing = transfer.("Example Ltd", closed)
    [settled, last] = for back <- [1, 20], do: transfer.("Sklep #{back}", Date.add(closed, -back))

    earlier = "earlier-missing-invoices"

    count = fn view ->
      view
      |> element("h1")
      |> render()
      |> then(&Regex.run(~r/(\d+) spraw/, &1))
      |> Enum.at(1)
      |> String.to_integer()
    end

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")
    assert has_element?(view, "#inbox-section-month #item-missing-invoice-#{closing.id}")

    assert has_element?(
             view,
             "#inbox-section-earlier #item-#{earlier}-toggle",
             "2 przelewy z wcześniejszych miesięcy"
           )

    all = count.(view)

    open_item(view, earlier)
    open_item(view, "missing-invoice-#{settled.id}")

    render_hook(view, "decide_item", %{
      "id" => "missing-invoice-#{settled.id}",
      "decision" => "skip_transaction"
    })

    # The last one is still of an earlier month, so it does not stand on its own.
    assert has_element?(view, "#item-#{earlier}-toggle", "1 przelew z wcześniejszych miesięcy")
    assert has_element?(view, "#item-#{earlier} #item-missing-invoice-#{last.id}")
    assert count.(view) == all

    refute has_element?(view, "#item-#{earlier}-snooze", "Usuń powiadomienie")
    render_hook(view, "snooze_item", %{"id" => earlier, "days" => "30"})
    refute has_element?(view, "#inbox-section-earlier")
    assert count.(view) == all - 1

    view |> element("#inbox-put-aside-toggle") |> render_click()
    assert has_element?(view, "#put-aside-#{earlier}", "1 przelew z wcześniejszych miesięcy")
    refute has_element?(view, "#put-aside-#{earlier}-remove")
    view |> element("#put-aside-#{earlier}-restore") |> render_click()
    assert has_element?(view, "#item-#{earlier}")
  end

  test "costs that arrived long overdue share a row, which asks the assistant about them and opens them to pay",
       %{conn: conn} do
    admin = admin_fixture(%{plan: :przedsiebiorca})
    organization_id = admin.member.organization_id
    today = LocalDate.today()

    arrived_today =
      &seed_cost_invoice!(organization_id, "FV/#{&1}", Date.add(today, -&1), "-100.00", %{
        inserted_at: DateTime.utc_now()
      })

    [first, second, third] = Enum.map([90, 60, 15], arrived_today)

    # A few days late on arrival, or long overdue but here on time: each keeps its own row.
    fresh = arrived_today.(14)
    in_time = seed_cost_invoice!(organization_id, "FV/OLD", Date.add(today, -100), "-100.00")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")

    assert has_element?(view, "#item-old-costs-toggle", "3 stare koszty po terminie")
    assert has_element?(view, "#item-old-costs-ask", "Zapytaj")

    for invoice <- [fresh, in_time],
        do: assert(has_element?(view, "#item-overdue-cost-#{invoice.id}"))

    refute has_element?(view, "#item-overdue-cost-#{first.id}")

    open_item(view, "old-costs")
    open_item(view, "overdue-cost-#{first.id}")

    assert has_element?(
             view,
             "#item-old-costs #item-overdue-cost-#{first.id}-panel [data-copy-text$='FV/90']"
           )

    # Settling one leaves the row open on the others; the last one stands on its own.
    render_hook(view, "snooze_item", %{"id" => "overdue-cost-#{first.id}", "days" => "30"})

    assert has_element?(
             view,
             "#item-old-costs-toggle[aria-expanded=true]",
             "2 stare koszty po terminie"
           )

    assert has_element?(view, "#item-old-costs #item-overdue-cost-#{third.id}")

    render_hook(view, "snooze_item", %{"id" => "overdue-cost-#{second.id}", "days" => "30"})
    refute has_element?(view, "#item-old-costs")
    assert has_element?(view, "#item-overdue-cost-#{third.id}")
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

  test "the calendar shows an admin the team's absences, shared birthdays and taxes, and others nothing",
       %{conn: conn} do
    admin = admin_fixture(%{plan: :przedsiebiorca})
    organization_id = admin.member.organization_id
    today = "Europe/Warsaw" |> DateTime.now!() |> DateTime.to_date()
    # 1990 had no 29 February.
    day = Enum.find([today, Date.add(today, 1)], &({&1.month, &1.day} != {2, 29}))
    born = Date.new!(1990, day.month, day.day)

    absent = user_in_org_fixture(organization_id, %{name: "Jan Kowalski"})
    shares = user_in_org_fixture(organization_id, %{name: "Anna Nowak"})
    keeps_private = user_in_org_fixture(organization_id, %{name: "Ewa Lis"})

    Ash.Seed.update!(shares.member, %{birthday: born, birthday_visibility: :full_date})
    Ash.Seed.update!(keeps_private.member, %{birthday: born, birthday_visibility: :not_shared})

    Timetracker.create_leave_request!(
      %{starts_on: today, ends_on: Date.add(today, 2), reason: :rest, note: "secret plans"},
      scope: %Scope{actor: absent, tenant: organization_id}
    )

    for {month, amount} <- [{-1, "-1200.00"}, {0, "-1500.40"}] do
      Ash.Seed.seed!(ExpectedTransaction, %{
        organization_id: organization_id,
        forecast_key: today |> Date.shift(month: month) |> Calendar.strftime("vat:%Y-%m"),
        date: day,
        amount: Money.new!(:PLN, amount),
        description: "VAT",
        counterparty_name: "Urząd Skarbowy"
      })
    end

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")
    view |> element("#inbox-view a", "Kalendarz") |> render_click()
    calendar = view |> element("#inbox-calendar") |> render()

    assert calendar =~ "Jan Kowalski"
    assert calendar =~ "Anna Nowak"
    refute calendar =~ "Ewa Lis"
    refute has_element?(view, ~s(#inbox-calendar a[aria-label*="1990"]))
    refute has_element?(view, ~s(#inbox-calendar [data-tippy-content*="1990"]))
    refute calendar =~ "secret plans"
    # Only the amount of the month that has not ended yet is approximate.
    assert calendar =~ ~r/>\s*1\s?200\szł/u
    assert calendar =~ ~r/~1\s?500\szł/u

    for role <- UserRole.roles() -- [:admin] do
      member = user_in_org_fixture(organization_id, %{name: "Piotr Zając", role: role})

      {:ok, view, _html} =
        build_conn() |> log_in_user(member) |> live(~p"/skrzynka?widok=kalendarz")

      refute has_element?(view, "#inbox-calendar")
      refute has_element?(view, "#inbox-view")
    end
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

  test "a cost invoice file that could not be read is read again or replaced from its row", %{
    conn: conn
  } do
    admin = admin_fixture()
    organization_id = admin.member.organization_id

    seed = fn name, error_code ->
      Ash.Seed.seed!(Blob, %{
        organization_id: organization_id,
        blob_path: "#{organization_id}/#{name}",
        blob_checksum: name,
        original_filename: name,
        processing_target: :cost_invoice,
        processing_state: :failed,
        processing_metadata: %{
          "error_code" => error_code,
          "error_message" => "Could not process the file."
        }
      })
    end

    blurred = seed.("rozmazany.pdf", "invalid_document")
    broken_off = seed.("przerwany.pdf", "processing_failed")
    id = &"unread-file-#{&1.id}-#{DateTime.to_unix(&1.updated_at)}"

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/skrzynka")

    # What may help is the row's button; the other way waits in the opened row.
    assert has_element?(view, "#item-#{id.(blurred)}", "rozmazany.pdf")
    refute has_element?(view, "#item-#{id.(blurred)}-read_file_again")
    assert has_element?(view, "#item-#{id.(broken_off)}-read_file_again")
    refute has_element?(view, "#item-#{id.(broken_off)}-better-file")
    open_item(view, id.(blurred))
    assert has_element?(view, "#item-#{id.(blurred)}-panel #item-#{id.(blurred)}-read_file_again")

    view |> element("#item-#{id.(blurred)}-better-file") |> render_click()

    file =
      file_input(view, "#inbox-better-file-form", :better_file, [
        %{name: "ostry.pdf", content: "a sharper scan", type: "application/pdf"}
      ])

    view |> element("#inbox-better-file-form") |> render_change(%{"_target" => ["better_file"]})
    # The picker of another row, opened while the file is being sent, does not move it there.
    render_hook(view, "choose_better_file", %{"id" => id.(broken_off)})
    render_upload(file, "ostry.pdf")

    render_hook(view, "decide_item", %{"id" => id.(broken_off), "decision" => "read_file_again"})

    # Both failed again, as no OpenAI answers in tests: each file has one row, the better one in place of the old.
    names =
      [actor: admin, tenant: organization_id]
      |> Blobs.list_unread_cost_files!()
      |> Enum.map(& &1.original_filename)

    assert Enum.sort(names) == ["ostry.pdf", "przerwany.pdf"]
    refute has_element?(view, "#inbox-queue", "rozmazany.pdf")
    assert has_element?(view, "#inbox-queue", "ostry.pdf")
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
      ksef_permanent_storage_date: NaiveDateTime.new!(Date.add(due_date, -14), ~T[12:00:00]),
      inserted_at: DateTime.new!(Date.add(due_date, -14), ~T[12:00:00])
    }

    Ash.Seed.seed!(CostInvoice, Map.merge(attributes, overrides))
  end

  # Both in the order of their ids, which decides between equal ones.
  defp seed_equal_costs!(organization_id, days_ago, amount, overrides \\ %{}) do
    due_date = Date.add(LocalDate.today(), -days_ago)

    ["FV/1/A", "FV/2/A"]
    |> Enum.map(&seed_cost_invoice!(organization_id, &1, due_date, amount, overrides))
    |> Enum.sort_by(& &1.id)
  end

  defp seed_equal_payments!(organization_id, days_ago, amount) do
    Enum.sort_by(
      for(_payment <- 1..2, do: seed_payment!(organization_id, days_ago, amount)),
      & &1.id
    )
  end

  # Its title names no invoice.
  defp seed_refund!(organization_id, booked_on, attrs \\ %{}) do
    Ash.Seed.seed!(
      Transaction,
      Map.merge(
        %{
          bank_account_id: bank_account_fixture_for_organization!(organization_id).id,
          organization_id: organization_id,
          amount: Money.new!(:PLN, "200.00"),
          debtor_name: "Acme Sp. z o.o.",
          creditor_name: "Firmowid Sp. z o.o.",
          remittance_information_unstructured: "Zwrot KOR 3/2026",
          booking_date: booked_on,
          value_date: booked_on
        },
        attrs
      )
    )
  end

  defp seed_payment!(organization_id, days_ago, amount, creditor_name \\ "Acme Sp. z o.o.") do
    booked_on = Date.add(LocalDate.today(), -days_ago)

    Ash.Seed.seed!(Transaction, %{
      bank_account_id: bank_account_fixture_for_organization!(organization_id).id,
      organization_id: organization_id,
      amount: Money.new!(:PLN, amount),
      creditor_name: creditor_name,
      remittance_information_unstructured: "Zapłata za fakturę",
      booking_date: booked_on,
      value_date: booked_on
    })
  end

  # The rows an overdue cost and a transfer can have. A row's whole id, as the parts of a row have
  # ids that start with it.
  defp proposed?(view, invoice, transfer), do: has_element?(view, "#item-#{Refusals.overdue_inbox_id(invoice, transfer)}")

  defp to_pay?(view, invoice), do: has_element?(view, "#item-overdue-cost-#{invoice.id}")

  # These transfers are of earlier months, whose rows show once their item is open.
  defp misses_invoice?(view, transfer) do
    earlier = "earlier-missing-invoices"

    if has_element?(view, "#item-#{earlier}-toggle[aria-expanded=false]"),
      do: open_item(view, earlier)

    has_element?(view, "#item-missing-invoice-#{transfer.id}")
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
