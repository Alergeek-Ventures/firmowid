defmodule FirmowidWeb.Transfers.Views.BatchTest do
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Finances
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.LocalDate
  alias Firmowid.Payroll
  alias Firmowid.Payroll.MemberPayrollInput
  alias Firmowid.Payroll.UserSalary
  alias Firmowid.Scope

  @known "61109010140000071219812874"
  @new "93102000030000777788889999"

  setup %{conn: conn} do
    admin = admin_fixture()
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}

    Finances.create_manual_bank_account!(
      %{iban: "PL27114020040000300201355387", name: "Główne", currency: "PLN"},
      scope: scope
    )

    %{conn: log_in_user(conn, admin), scope: scope}
  end

  test "downloads one file with the chosen cost invoices and leaves them unpaid", %{
    conn: conn,
    scope: scope
  } do
    first = invoice!(scope, amount: "-100.10")
    second = invoice!(scope, amount: "-200.25")
    _not_chosen = invoice!(scope, amount: "-999.00")

    {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")
    assert has_element?(view, "#transfers-download[disabled]")

    choose(view, [first, second])
    assert view |> element("#transfers-total") |> render() =~ "300,35"

    view |> form("#transfers-form") |> render_submit()
    assert_push_event(view, "download-transfers", %{content: file, filename: "faktury-" <> _rest})

    amounts =
      for line <- String.split(file, "\r\n", trim: true),
          do: line |> String.split(",") |> Enum.at(2)

    assert Enum.sort(amounts) == ["10010", "20025"]

    assert [_, _, _] = CostInvoice.list!(%{reconciliation: :pending}, scope: scope)

    # A hand-added account gets no transfers, so nothing is promised about them.
    assert closing_note(view) ==
             Gettext.gettext(Firmowid.Gettext, "Do not import the same file twice.")

    for account <- Finances.list_bank_accounts!(scope: scope),
        do: Ash.Seed.update!(account, %{gocardless_id: "connected"})

    {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")

    refute closing_note(view) ==
             Gettext.gettext(Firmowid.Gettext, "Do not import the same file twice.")
  end

  test "shows invoices that cannot be in the file with the reason", %{conn: conn, scope: scope} do
    without_account = invoice!(scope, account_number: nil)
    invoice!(scope, split_payment: true)
    paid_by_card = invoice!(scope, payment_method: :card)

    {:ok, view, html} = live(conn, ~p"/fakturowanie/przelewy")

    # Nothing in Firmowid changes an invoice's account number, so there is nothing to fill in.
    assert has_element?(view, "#transfers-pay-in-bank [data-reason=no_account]")
    assert has_element?(view, "#transfers-pay-in-bank a[href='/kosztowe/#{without_account.id}']")
    refute has_element?(view, "#transfers-pay-in-bank a[aria-label]")
    refute has_element?(view, "#transfers-to-complete")
    assert has_element?(view, "#transfers-pay-in-bank [data-reason=split_payment]")
    refute has_element?(view, "#transfers-payable")
    refute has_element?(view, "#transfers-panel")
    refute html =~ paid_by_card.invoice_identifier
  end

  test "pays an invoice added twice once, and only what is left of it", %{
    conn: conn,
    scope: scope
  } do
    twice = [invoice_identifier: "FV/1", paid_before_issue: Decimal.new("40")]
    copy = invoice!(scope, twice)
    from_ksef = invoice!(scope, [ksef_number: "KSEF-1", account_is_factors: true] ++ twice)

    invoice!(scope, invoice_identifier: "FV/2", split_payment: true)
    invoice!(scope, invoice_identifier: "FV/2", paid_before_issue: Decimal.new("100"))

    {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")
    assert has_element?(view, "#transfer-#{from_ksef.id} [data-note=partly-paid]")
    assert has_element?(view, "#transfer-#{from_ksef.id} [data-note=factor]")
    assert has_element?(view, "#transfers-left-out [data-reason=repeated]")
    # Not "pay it in your bank", which the split payment of the unpaid copy would say.
    assert has_element?(view, "#transfers-left-out [data-reason=other_copy_paid]")
    refute has_element?(view, "#transfers-left-out [data-note]")

    # Also when the browser sends the copy's id, as from a page opened before the other one came.
    render_change(view, "change", %{"wybrane" => [copy.id, from_ksef.id]})
    view |> form("#transfers-form") |> render_submit()
    assert_push_event(view, "download-transfers", %{content: file})
    assert [line] = String.split(file, "\r\n", trim: true)
    assert line =~ ",6000,"
  end

  test "says that the amount to pay outside the file is what is left", %{conn: conn, scope: scope} do
    invoice!(scope, split_payment: true, paid_before_issue: Decimal.new("40"))

    {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")
    assert has_element?(view, "#transfers-pay-in-bank [data-note=partly-paid]")
  end

  test "warns about a changed account of the seller before the download", %{
    conn: conn,
    scope: scope
  } do
    today = LocalDate.today()
    invoice!(scope, issue_date: Date.add(today, -30), account_number: @known)
    changed = invoice!(scope, issue_date: today, account_number: @new)

    {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")
    refute has_element?(view, "#transfer-account-warning-#{changed.id}")

    choose(view, [changed])
    assert has_element?(view, "#transfer-account-warning-#{changed.id}")
  end

  test "selects all but a changed account, which is chosen only by hand", %{
    conn: conn,
    scope: scope
  } do
    today = LocalDate.today()
    usual = invoice!(scope, issue_date: Date.add(today, -30), account_number: @known)
    changed = invoice!(scope, issue_date: today, account_number: @new)
    {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")

    view |> element("#transfers-select-all") |> render_click()
    assert has_element?(view, "#transfer-choice-#{usual.id}[checked]")
    refute has_element?(view, "#transfer-choice-#{changed.id}[checked]")

    choose(view, [usual, changed])
    assert has_element?(view, "#transfer-choice-#{changed.id}[checked]")

    # With anything chosen the link clears it all.
    view |> element("#transfers-select-all") |> render_click()
    refute has_element?(view, "#transfers-payable input[checked]")
  end

  test "shows a warning that appeared meanwhile instead of the file", %{conn: conn, scope: scope} do
    today = LocalDate.today()
    changed = invoice!(scope, issue_date: today, account_number: @new)
    {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")
    choose(view, [changed])

    invoice!(scope, issue_date: Date.add(today, -30), account_number: @known)
    view |> form("#transfers-form") |> render_submit()

    refute_push_event(view, "download-transfers", %{}, 0)
    assert has_element?(view, "#transfer-account-warning-#{changed.id}")
  end

  test "refuses a file that differs from the list on screen", %{conn: conn, scope: scope} do
    invoice = invoice!(scope, [])
    {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")
    choose(view, [invoice])

    Ash.Seed.update!(invoice, %{amount: Money.new!(:PLN, "-500.00")})

    view |> form("#transfers-form") |> render_submit()
    refute_push_event(view, "download-transfers", %{}, 0)
    assert view |> element("#transfers-total") |> render() =~ "500,00"

    # A page left open overnight still shows yesterday's date.
    yesterday = LocalDate.today() |> Date.add(-1) |> Date.to_iso8601()
    view |> form("#transfers-form") |> render_submit(%{"data" => yesterday})
    refute_push_event(view, "download-transfers", %{}, 0)

    Ash.Seed.update!(invoice, %{skip_invoicing: true})
    render_click(view, "lv:clear-flash")
    view |> form("#transfers-form") |> render_submit()
    assert %{"error" => _message} = :sys.get_state(view.pid).socket.assigns.flash
  end

  test "never hides a chosen invoice that is long overdue", %{conn: conn, scope: scope} do
    long_ago = Date.add(LocalDate.today(), -90)
    older = invoice!(scope, issue_date: long_ago)
    recent = invoice!(scope, [])
    {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")
    refute has_element?(view, "#transfer-#{older.id}")

    # After a lost connection the browser sends the form of the old page to a new one, which again
    # shows only recent invoices.
    render_change(view, "change", %{"wybrane" => [older.id, recent.id]})
    assert has_element?(view, "#transfer-choice-#{older.id}[checked]")

    # The due date changes while the page is open.
    Ash.Seed.update!(recent, %{issue_date: long_ago, sale_date: long_ago})
    view |> form("#transfers-form") |> render_submit()
    assert has_element?(view, "#transfer-choice-#{recent.id}[checked]")
  end

  test "shows older invoices at once when nothing else can be paid", %{conn: conn, scope: scope} do
    long_ago = Date.add(LocalDate.today(), -90)
    unfillable = invoice!(scope, issue_date: long_ago, account_number: nil)

    # Nothing recent at all, so the list is not left with the link alone.
    {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")
    assert has_element?(view, "#transfers-pay-in-bank")
    refute has_element?(view, "#transfers-show-older")

    older = invoice!(scope, issue_date: long_ago)
    Ash.Seed.update!(unfillable, %{issue_date: LocalDate.today(), sale_date: LocalDate.today()})

    {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")

    assert has_element?(view, "#transfers-panel")
    assert has_element?(view, "#transfer-choice-#{older.id}")
    refute has_element?(view, "#transfer-choice-#{older.id}[checked]")
    refute has_element?(view, "#transfers-show-older")
  end

  test "blocks a file with more transfers than the bank takes", %{conn: conn, scope: scope} do
    # The paying account of the setup is at mBank, which takes up to 50 transfers in a file.
    invoices = for _ <- 1..51, do: invoice!(scope, [])
    {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")

    choose(view, invoices)

    assert has_element?(
             view,
             "#transfers-download[disabled][aria-describedby=transfers-too-large]"
           )

    assert has_element?(view, "[role=status] #transfers-too-large")
    # Only the number is over, so the size is not the reason given.
    refute view |> element("#transfers-too-large") |> render() =~ "kB"
    view |> form("#transfers-form") |> render_submit()
    refute_push_event(view, "download-transfers", %{}, 0)

    choose(view, tl(invoices))
    refute has_element?(view, "#transfers-too-large")
    refute has_element?(view, "#transfers-download[disabled]")
    view |> form("#transfers-form") |> render_submit()
    assert_push_event(view, "download-transfers", %{content: file})
    assert length(String.split(file, "\r\n", trim: true)) == 50
  end

  test "blocks a file larger than the bank takes, also with fewer transfers", %{
    conn: conn,
    scope: scope
  } do
    # The payer's name is on every line, so a long one makes fewer than 50 transfers fill the file.
    scope.tenant
    |> Firmowid.Core.get_organization!(authorize?: false)
    |> Ash.Seed.update!(%{name: String.duplicate("Przedsiębiorstwo ", 4)})

    invoices = for _ <- 1..50, do: invoice!(scope, [])
    {:ok, view, _html} = live(conn, ~p"/fakturowanie/przelewy")

    choose(view, invoices)
    assert has_element?(view, "#transfers-download[disabled]")
    assert has_element?(view, "#transfers-too-large", "kB")
    view |> form("#transfers-form") |> render_submit()
    refute_push_event(view, "download-transfers", %{}, 0)

    choose(view, Enum.take(invoices, 40))
    refute has_element?(view, "#transfers-too-large")
    refute has_element?(view, "#transfers-download[disabled]")
  end

  test "pays only complete payouts of employees with an account", %{conn: conn, scope: scope} do
    month = ~D[2026-01-01]
    paid = employee!(scope, "Jan Kowalski", "PL93102000030000777788889999", month)
    without_account = employee!(scope, "Anna Nowak", nil, month)
    incomplete = user_in_org_fixture(scope.tenant, %{name: "Ewa Przykład"})
    salary!(scope, incomplete)

    almost = employee!(scope, "Piotr Prawie", "PL93102000030000777788889999", month)

    [input] =
      MemberPayrollInput.list!(%{member_id: almost.member.id, salary_month: month}, scope: scope)

    MemberPayrollInput.update!(input, %{single_payment: nil}, scope: scope)

    # The same gap and no account number: two, one more than is named in the row.
    second = employee!(scope, "Zofia Dwa", nil, month)

    [input] =
      MemberPayrollInput.list!(%{member_id: second.member.id, salary_month: month}, scope: scope)

    MemberPayrollInput.update!(input, %{single_payment: nil}, scope: scope)

    # Paid twice this month, which the calculation does not cover.
    unsupported = employee!(scope, "Olga Sprawdzana", "PL93102000030000777788889999", month)

    [input] =
      MemberPayrollInput.list!(%{member_id: unsupported.member.id, salary_month: month},
        scope: scope
      )

    MemberPayrollInput.update!(input, %{single_payment: false}, scope: scope)

    # Youth relief needs a date of birth, which only the person can give.
    unborn = employee!(scope, "Ula Urodzona", "PL93102000030000777788889999", month)
    Ash.Seed.update!(unborn.member, %{birthday: nil})
    [declaration] = Payroll.list_tax_declarations!(%{member_id: unborn.member.id}, scope: scope)
    Ash.Seed.update!(declaration, %{youth_relief: :apply})

    {:ok, view, _html} = live(conn, ~p"/zarzadzanie/pracownicy/przelewy?miesiac=2026-01-01")

    assert has_element?(view, "#transfer-#{paid.member.id}", "4420,43")
    refute has_element?(view, "#transfer-#{without_account.member.id}")
    assert has_element?(view, "#transfers-to-complete [data-reason=no_account]")
    assert has_element?(view, "#transfers-to-complete [data-reason=payout_incomplete]")

    # A single gap is named, more are counted and listed in a tooltip.
    row = fn name ->
      view |> element("#transfers-to-complete li", name) |> render() |> LazyHTML.from_fragment()
    end

    one = row.("Piotr Prawie")
    reason = one |> LazyHTML.query("[data-missing]") |> LazyHTML.text() |> String.trim()
    assert reason =~ ~r/: \p{Ll}[^,]*$/u
    assert one |> LazyHTML.query("[data-tippy-content]") |> Enum.empty?()

    two = row.("Zofia Dwa")
    assert ["2"] = two |> LazyHTML.query("[data-missing]") |> LazyHTML.attribute("data-missing")

    [list] =
      two |> LazyHTML.query("[data-tippy-content]") |> LazyHTML.attribute("data-tippy-content")

    assert [_, _] = names = String.split(list, "\n")
    assert Enum.all?(names, &(&1 =~ ~r/^\p{Lu}/u))
    assert two |> LazyHTML.query("[tabindex][aria-describedby]") |> Enum.count() == 1

    # The button leads to where the gap can be filled in: the profile, a document to upload, or
    # just the profile when only the person can; what needs checking is on the first tab.
    path = fn user, tab ->
      "/zarzadzanie/pracownicy/#{user.member.id}#{tab}?miesiac=2026-01-01"
    end

    for {name, action, href} <- [
          {"Zofia Dwa", "Complete", path.(second, "/profil")},
          {"Piotr Prawie", "Add document", path.(almost, "/dokumenty")},
          {"Ula Urodzona", "View profile", path.(unborn, "/profil")},
          {"Olga Sprawdzana", "Check", path.(unsupported, "")}
        ] do
      assert [^href, ^href] = name |> row.() |> LazyHTML.query("a") |> LazyHTML.attribute("href")
      label = Gettext.pgettext(Firmowid.Gettext, "transfer batch", action)
      assert has_element?(view, ~s(#transfers-to-complete a[aria-label="#{label}: #{name}"]))
    end

    # Nothing Zofia misses hides further facts; Ewa has no contract yet.
    assert two |> LazyHTML.query("[data-at-least]") |> Enum.empty?()
    assert Enum.count(LazyHTML.query(row.("Ewa Przykład"), "[data-at-least]")) == 1

    view |> form("#transfers-form") |> render_submit()
    assert_push_event(view, "download-transfers", %{content: file})
    assert [line] = String.split(file, "\r\n", trim: true)
    assert line =~ ",442043,"
    assert line =~ ~s("Wynagrodzenie za 01.2026")

    # A December with no date in its payroll facts: the contract already has its payment day, so
    # only a document can bring the date, though the profile is where the schedule is set.
    december = ~D[2026-12-01]
    undated = employee!(scope, "Dawid Grudniowy", "PL93102000030000777788889999", december)

    [contract] = Payroll.list_employment_contracts!(%{member_id: undated.member.id}, scope: scope)
    Ash.Seed.update!(contract, %{payout_day: 10, payout_month_offset: 1})

    [input] =
      MemberPayrollInput.list!(%{member_id: undated.member.id, salary_month: december},
        scope: scope
      )

    MemberPayrollInput.update!(input, %{payout_date: nil, payout_date_basis: nil}, scope: scope)

    {:ok, view, _html} = live(conn, ~p"/zarzadzanie/pracownicy/przelewy?miesiac=2026-12-01")

    assert has_element?(
             view,
             ~s(#transfers-to-complete a[href="/zarzadzanie/pracownicy/#{undated.member.id}/dokumenty?miesiac=2026-12-01"])
           )
  end

  test "keeps payouts from everyone but an admin, and costs from who cannot see them", %{
    scope: scope
  } do
    accountant =
      log_in_user(build_conn(), user_in_org_fixture(scope.tenant, %{role: :accountant}))

    assert {:error, {:redirect, _}} = live(accountant, ~p"/zarzadzanie/pracownicy/przelewy")

    # Both pages are one LiveView, so a live patch skips the check of the mount.
    {:ok, costs, _html} = live(accountant, ~p"/fakturowanie/przelewy")
    assert {:error, {:redirect, _}} = render_patch(costs, ~p"/zarzadzanie/pracownicy/przelewy")

    seller =
      log_in_user(build_conn(), user_in_org_fixture(scope.tenant, %{role: :sales_invoicing}))

    assert {:error, {:redirect, _}} = live(seller, ~p"/fakturowanie/przelewy")
  end

  defp choose(view, invoices) do
    view |> form("#transfers-form") |> render_change(%{"wybrane" => Enum.map(invoices, & &1.id)})
  end

  defp closing_note(view) do
    view
    |> element("#transfers-closing-note")
    |> render()
    |> String.replace(~r/<[^>]*>/, "")
    |> String.trim()
  end

  defp invoice!(scope, attrs) do
    attrs = Map.new(attrs)
    issue_date = Map.get(attrs, :issue_date, LocalDate.today())

    Ash.Seed.seed!(
      CostInvoice,
      Map.merge(
        %{
          organization_id: scope.tenant,
          seller: "Acme Sp. z o.o.",
          seller_nip: "1234563218",
          invoice_identifier: "FV/#{System.unique_integer([:positive])}",
          sale_date: issue_date,
          issue_date: issue_date,
          account_number: @known,
          skip_invoicing: false
        },
        Map.put(attrs, :amount, Money.new!(:PLN, Map.get(attrs, :amount, "-100.00")))
      )
    )
  end

  defp employee!(scope, name, account, month) do
    user = user_in_org_fixture(scope.tenant, %{name: name})
    Ash.Seed.update!(user.member, %{name: name, bank_account_number: account})
    salary!(scope, user)
    contract!(scope, user)

    Payroll.create_tax_declaration!(
      %{
        member_id: user.member.id,
        received_on: month,
        applies_from: month,
        tax_residency: :poland,
        pit2: :one_twelfth,
        employee_costs: :standard,
        youth_relief: :waived,
        pit0: :none,
        tax_mode: :standard,
        preferential: :none,
        copyright_costs: false,
        ppk: :none
      },
      scope: scope
    )

    MemberPayrollInput.create!(
      %{
        member_id: user.member.id,
        salary_month: month,
        payout_date: ~D[2026-02-02],
        payout_date_basis: :actual,
        gross: Decimal.new("6000"),
        prior_taxable_income: Decimal.new(0),
        prior_social_base: Decimal.new(0),
        prior_exempt_income: Decimal.new(0),
        employer_ppk_income: Decimal.new(0),
        single_payment: true,
        standard_pay: true
      },
      scope: scope
    )

    user
  end

  defp salary!(scope, user) do
    Ash.Seed.seed!(UserSalary, %{
      member_id: user.member.id,
      organization_id: scope.tenant,
      hourly_rate: Decimal.new(100),
      starts_at: ~U[2025-12-01 00:00:00Z]
    })
  end

  defp contract!(scope, user) do
    blob =
      Ash.Seed.seed!(Firmowid.Blobs.Blob, %{
        blob_path: "/test/payroll/#{System.unique_integer([:positive])}.pdf",
        blob_checksum: "payroll-#{System.unique_integer([:positive])}",
        original_filename: "payroll.pdf",
        organization_id: scope.tenant
      })

    Ash.Seed.seed!(Firmowid.Payroll.UserEmploymentContract, %{
      organization_id: scope.tenant,
      member_id: user.member.id,
      starts_at: ~D[2025-12-01],
      salary: Money.new!(:PLN, 100),
      blob_id: blob.id,
      status: :active,
      contract_type: :uop
    })
  end
end
