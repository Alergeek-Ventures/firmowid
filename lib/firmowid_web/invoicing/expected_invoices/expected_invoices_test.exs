defmodule FirmowidWeb.Invoicing.ExpectedInvoices.ExpectedInvoicesTest do
  @moduledoc false
  use FirmowidWeb.ConnCase

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Core
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.InvoicingFixtures
  alias Firmowid.LocalDate
  alias Firmowid.Scope
  alias FirmowidWeb.Search.Utilities.SearchIndex

  test "a forecast stands on the invoice list until one invoice is issued from it", %{conn: conn} do
    Oban.Testing.with_testing_mode(:manual, fn ->
      admin = admin_fixture(%{plan: :mini})
      scope = Scope.new!(admin, admin.member.organization_id)

      set_address!(scope)

      InvoicingFixtures.connect_ksef!(scope.tenant)
      expected = expected_invoice!(scope)
      conn = log_in_user(conn, admin)

      {:ok, list, _html} = live(conn, ~p"/fakturowanie?filtr=faktury")
      render_async(list)
      assert has_element?(list, "##{expected.id}-row", "Acme Sp. z o.o.")

      {:ok, page, _html} = live(conn, ~p"/prognozy-faktur/#{expected.id}")
      page |> element("#issue-expected-invoice") |> render_click()
      {wizard_path, _flash} = assert_redirect(page)
      {:ok, second_wizard} = WizardState.create_from_expected_invoice(expected.id, scope: scope)

      # The invoice exists only once it is issued.
      assert [] = Invoicing.list_sales_invoices!(scope: scope)

      {:ok, wizard, _html} = live(conn, wizard_path)
      assert has_element?(wizard, "#confirm-invoice-button:not([disabled])")

      %{"szkic_kreatora" => id} =
        wizard_path |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

      {:ok, invoice} = WizardState.issue(id, %{invoice_number: "FV/1/2026"}, scope: scope)
      invoice = Ash.load!(invoice, [:amount_due], scope: scope)
      assert Money.equal?(invoice.amount_due, expected.amount)
      assert invoice.due_date == Date.add(LocalDate.today(), 14)

      assert Invoicing.get_expected_invoice!(expected.id, scope: scope).sales_invoice_id ==
               invoice.id

      # A second wizard, opened before the invoice was issued, issues nothing.
      assert {:error, _already_created} =
               WizardState.issue(second_wizard.id, %{invoice_number: "FV/99/2026"}, scope: scope)

      assert [_only_one] = Invoicing.list_sales_invoices!(scope: scope)

      {:ok, list, _html} = live(conn, ~p"/fakturowanie?filtr=faktury")
      render_async(list)
      refute has_element?(list, "##{expected.id}-row")
      assert has_element?(list, "##{invoice.id}-row")
    end)
  end

  test "the open page follows its draft, and a skipped forecast is found in the search", %{
    conn: conn
  } do
    admin = admin_fixture(%{plan: :mini})
    scope = Scope.new!(admin, admin.member.organization_id)

    set_address!(scope)

    expected = expected_invoice!(scope)

    {:ok, draft} =
      Invoicing.create_invoice_draft_from_expected_invoice(%{expected_invoice_id: expected.id},
        scope: scope
      )

    {:ok, page, _html} = conn |> log_in_user(admin) |> live(~p"/prognozy-faktur/#{expected.id}")
    assert has_element?(page, "#expected-invoice-card")
    :ok = Invoicing.destroy_sales_invoice(draft, scope: scope)
    assert has_element?(page, "#issue-expected-invoice")

    page |> element("#skip-expected-invoice") |> render_click()

    assert Enum.any?(
             SearchIndex.read(:sales, scope),
             &(&1.id == expected.id and &1.status == :skipped)
           )
  end

  test "a person changes one occurrence, then its cycle, and pauses it", %{conn: conn} do
    admin = admin_fixture(%{plan: :mini})
    scope = Scope.new!(admin, admin.member.organization_id)
    set_address!(scope)
    today = LocalDate.today()
    input = Map.merge(input(), %{issue_date: today, internal_note: "Call before issuing"})

    invoice =
      Invoicing.draft_sales_invoice!(
        %{
          input:
            input
            |> Map.drop([:issue_date, :payment_days])
            |> Map.merge(%{ksef_invoice_kind: :vat, sale_date: today, due_date: today})
        },
        scope: scope
      )

    {:ok, cycle} =
      Invoicing.start_recurring_invoice(
        input,
        invoice.id,
        %{rhythm: :monthly, issue_day: today.day},
        scope: scope
      )

    [changed | others] =
      Invoicing.list_expected_invoices!(%{open: true}, scope: scope, page: false)

    conn = log_in_user(conn, admin)

    {:ok, edit, _html} = live(conn, ~p"/prognozy-faktur/#{changed.id}/edytuj")
    edit |> form("#expected-invoice-form", price("1.250,00")) |> render_submit()
    assert has_element?(edit, "#expected-invoice-error")
    edit |> form("#expected-invoice-form", price("250,00")) |> render_submit()

    {:ok, edit, _html} = live(conn, ~p"/prognozy-faktur/#{changed.id}/edytuj")
    edit |> form("#expected-invoice-form", %{form: %{internal_note: ""}}) |> render_submit()
    assert Invoicing.get_expected_invoice!(changed.id, scope: scope).internal_note == nil

    {:ok, invoice_page, _html} = live(conn, ~p"/sprzedazowe/#{invoice.id}")
    assert has_element?(invoice_page, "#cycle-settings")

    {:ok, settings, _html} = live(conn, ~p"/faktury-cykliczne/#{cycle.id}")
    settings |> form("#cycle-form", price("300,00")) |> render_submit()

    assert unit_price(changed, scope) == Decimal.normalize(Decimal.new(250))
    assert others != []

    for other <- others,
        do: assert(unit_price(other, scope) == Decimal.normalize(Decimal.new(300)))

    # A change that applies from a later day keeps to it when the form is saved again.
    [later | _] = others
    day = if today.day == 1, do: 2, else: 1

    Invoicing.update_recurring_invoice!(
      cycle,
      %{payment_days: 30},
      %{issue_day: day, changes_from: later.issue_date},
      scope: scope
    )

    {:ok, settings, _html} = live(conn, ~p"/faktury-cykliczne/#{cycle.id}")

    refute has_element?(
             settings,
             "#cycle-changes-from option[selected][value='#{changed.issue_date}']"
           )

    settings |> element("#pause-cycle") |> render_click()
    assert has_element?(settings, "#resume-cycle")
    assert [] = Invoicing.list_expected_invoices!(%{open: true}, scope: scope, page: false)

    conn = log_in_user(build_conn(), admin_fixture(%{plan: :mini}))
    assert_raise Ecto.NoResultsError, fn -> live(conn, ~p"/faktury-cykliczne/#{cycle.id}") end
  end

  defp set_address!(scope) do
    scope.tenant
    |> Core.get_organization!(scope: scope)
    |> Ash.Seed.update!(%{address: "ul. Testowa 1, 00-001 Warszawa"})
  end

  defp price(price), do: %{form: %{items: %{"0" => %{unit_price: price}}}}

  defp unit_price(expected, scope) do
    %{items: [item]} = Invoicing.get_expected_invoice!(expected.id, scope: scope)
    Decimal.normalize(item.unit_price)
  end

  defp expected_invoice!(scope), do: Invoicing.create_expected_invoice!(input(), scope: scope)

  defp input do
    %{
      issue_date: Date.add(LocalDate.today(), 5),
      payment_days: 14,
      buyer_type: :company,
      buyer_full_name: "Acme Sp. z o.o.",
      buyer_id: "5261040828",
      buyer_address: "ul. Polna 1, 00-001 Warszawa",
      seller_account_number: "61109010140000071219812874",
      sales_invoice_items: [
        %{name: "Consulting", quantity: 1, unit: "szt.", unit_price: "1000", vat_rate: "23"}
      ]
    }
  end
end
