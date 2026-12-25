defmodule FirmowidWeb.Management.Views.CounterpartiesTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Scope

  test "admin can create, edit, archive and restore a counterparty", %{conn: conn} do
    admin = admin_fixture()
    conn = log_in_user(conn, admin)
    counterparty_email = unique_user_email()

    {:ok, new_lv, new_html} = live(conn, ~p"/zarzadzanie/kontrahenci/dodaj")

    assert new_html =~ "Nowy kontrahent"

    new_lv
    |> form("form[phx-submit='save'][phx-change='validate']", %{
      "counterparty" => %{
        "type" => "company",
        "display_name" => "Acme",
        "tax_id" => "5261040828",
        "full_name" => "Acme Sp. z o.o.",
        "country" => "PL",
        "address" => "Prosta 1\n00-001 Warszawa",
        "email" => counterparty_email,
        "phone" => "+48123123123",
        "description" => "Pierwszy kontakt"
      }
    })
    |> render_submit()

    counterparty = get_counterparty_by_email!(admin, counterparty_email)

    assert_redirect(new_lv, ~p"/zarzadzanie/kontrahenci/#{counterparty.id}")

    {:ok, _show_lv, show_html} = live(conn, ~p"/zarzadzanie/kontrahenci/#{counterparty.id}")

    assert show_html =~ "Acme"
    assert show_html =~ "Archiwizuj"

    {:ok, edit_lv, edit_html} = live(conn, ~p"/zarzadzanie/kontrahenci/#{counterparty.id}/edycja")

    assert edit_html =~ "Edycja kontrahenta"

    edit_lv
    |> form("form[phx-submit='save'][phx-change='validate']", %{
      "counterparty" => %{
        "type" => "company",
        "display_name" => "Acme po edycji",
        "tax_id" => "5261040828",
        "full_name" => "Acme po edycji Sp. z o.o.",
        "country" => "PL",
        "address" => "Prosta 2\n00-002 Warszawa",
        "email" => counterparty_email,
        "phone" => "+48987654321",
        "description" => "Po aktualizacji"
      }
    })
    |> render_submit()

    assert_redirect(edit_lv, ~p"/zarzadzanie/kontrahenci/#{counterparty.id}")

    {:ok, show_lv, updated_show_html} =
      live(conn, ~p"/zarzadzanie/kontrahenci/#{counterparty.id}")

    assert updated_show_html =~ "Acme po edycji"
    assert updated_show_html =~ "Po aktualizacji"

    show_lv
    |> element("button", "Archiwizuj")
    |> render_click()

    assert render(show_lv) =~ "zarchiwizowany"
    assert render(show_lv) =~ "Przywróć kontrahenta"

    {:ok, _archive_lv, archive_html} = live(conn, ~p"/zarzadzanie/kontrahenci/archiwum")

    assert archive_html =~ "Acme po edycji"

    {:ok, archive_lv, _archive_html} = live(conn, ~p"/zarzadzanie/kontrahenci/archiwum")

    archive_lv
    |> element("button[phx-click='unarchive_counterparty'][phx-value-id='#{counterparty.id}']")
    |> render_click()

    {:ok, _active_lv, active_html} = live(conn, ~p"/zarzadzanie/kontrahenci")

    assert active_html =~ "Acme po edycji"
  end

  test "new counterparty form fetches company data by NIP", %{conn: conn} do
    admin = admin_fixture()
    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/zarzadzanie/kontrahenci/dodaj")

    Req.Test.stub(:nip_api, fn conn ->
      assert conn.request_path == "/api/search/nip/5261040828"

      Req.Test.json(conn, %{
        "result" => %{
          "subject" => %{
            "name" => "Acme Sp. z o.o.",
            "nip" => "5261040828",
            "statusVat" => "Czynny",
            "workingAddress" => "Prosta 1, 00-001 Warszawa"
          }
        }
      })
    end)

    assert has_element?(view, "label[for='counterparty_tax_id']", "NIP/ID*")
    assert has_element?(view, "button[phx-click='fetch_by_nip'][aria-label='Pobierz dane']")
    refute has_element?(view, "#counterparty_tax_id[pattern]")

    view
    |> form("#counterparty-form", %{"counterparty" => %{"tax_id" => "526-104-08-28"}})
    |> render_change(%{"_target" => ["counterparty", "tax_id"]})

    render_async(view)

    assert has_element?(view, "#counterparty_tax_id[value='5261040828']")
    assert has_element?(view, "#counterparty_display_name[value='Acme Sp. z o.o.']")
    assert has_element?(view, "#counterparty_full_name[value='Acme Sp. z o.o.']")
    assert has_element?(view, "#counterparty_address", "Prosta 1, 00-001 Warszawa")
    assert has_element?(view, "input[name='counterparty[country]'][value='PL']")
  end

  test "a school without a NIP is added as a unit of its municipality", %{conn: conn} do
    admin = admin_fixture()
    conn = log_in_user(conn, admin)
    scope = %Scope{actor: admin, tenant: admin.member.organization_id}

    municipality =
      Invoicing.create_counterparty!(
        %{full_name: "Gmina Przykładowo", tax_id: "1234563218", country: "PL"},
        scope: scope
      )

    {:ok, view, _html} = live(conn, ~p"/zarzadzanie/kontrahenci/dodaj")
    refute has_element?(view, "input[name='counterparty[unit_of_id]']")

    school = %{"type" => "unit", "full_name" => "Szkoła Podstawowa nr 5"}

    view
    |> form("#counterparty-form", %{"counterparty" => %{"type" => "unit"}})
    |> render_change()

    # A NIP of its own does not make up for the missing owner.
    for tax_id <- ["", "7654321011"] do
      view
      |> form("#counterparty-form", %{"counterparty" => Map.put(school, "tax_id", tax_id)})
      |> render_submit()

      assert has_element?(view, "#counterparty_unit_of_id[aria-invalid='true']")
    end

    {:ok, page, _html} = live(conn, ~p"/zarzadzanie/kontrahenci/#{municipality.id}")

    {:ok, view, _html} =
      page |> element("a[href*='nalezy_do=']") |> render_click() |> follow_redirect(conn)

    assert has_element?(
             view,
             "input[name='counterparty[unit_of_id]'][value='#{municipality.id}']"
           )

    {:ok, page, _html} =
      view
      |> form("#counterparty-form", %{"counterparty" => school})
      |> render_submit()
      |> follow_redirect(conn, ~p"/zarzadzanie/kontrahenci/#{municipality.id}")

    assert has_element?(page, "a", "Szkoła Podstawowa nr 5")

    assert [%{role: :recipient}] =
             Invoicing.list_counterparty_third_parties!(%{buyer_id: municipality.id},
               scope: scope
             )
  end

  test "new counterparty form validates NIP before fetching data", %{conn: conn} do
    admin = admin_fixture()
    conn = log_in_user(conn, admin)

    {:ok, view, _html} = live(conn, ~p"/zarzadzanie/kontrahenci/dodaj")

    view
    |> element("button[phx-click='fetch_by_nip']")
    |> render_click()

    assert has_element?(view, "#counterparty_tax_id[aria-invalid='true']")
    assert render(view) =~ "NIP jest wymagany"

    view
    |> form("form[phx-submit='save'][phx-change='validate']", %{
      "counterparty" => %{"tax_id" => "123"}
    })
    |> render_change()

    view
    |> element("button[phx-click='fetch_by_nip']")
    |> render_click()

    render_async(view)

    assert has_element?(view, "#counterparty_tax_id[aria-invalid='true']")
    assert render(view) =~ "musi być poprawnym numerem NIP"
  end

  test "shows when the counterparty usually pays, from three paid invoices on", %{conn: conn} do
    admin = admin_fixture()
    scope = current_scope(admin)
    bank_account = bank_account_fixture!(admin)
    conn = log_in_user(conn, admin)

    counterparty =
      Invoicing.create_counterparty!(
        %{
          type: :company,
          display_name: "Acme",
          full_name: "Acme Sp. z o.o.",
          tax_id: "1234563218",
          country: "PL",
          address: "Prosta 1, 00-001 Warszawa"
        },
        scope: scope
      )

    invoice! = fn attrs ->
      InvoicingFixtures.seed_sales_invoice!(
        Map.merge(
          %{
            invoice_number: "FV/#{System.unique_integer([:positive])}",
            counterparty_id: counterparty.id,
            buyer_full_name: "Acme Sp. z o.o.",
            buyer_type: :company,
            buyer_country: "PL",
            seller_display_name: "Our Company",
            issue_date: ~D[2026-01-01],
            payment_method: :transfer,
            currency: "PLN"
          },
          attrs
        ),
        scope: scope
      )
    end

    pay! = fn invoice, payments ->
      ids =
        for {date, amount} <- payments do
          Ash.Seed.seed!(Transaction, %{
            bank_account_id: bank_account.id,
            organization_id: scope.tenant,
            amount: Money.new!(:PLN, amount),
            booking_date: date,
            value_date: date
          }).id
        end

      Invoicing.connect_sales_invoice_transactions!(invoice, ids, scope: scope)
    end

    # In two transfers, the last one 3 days late; then 10 days early.
    pay!.(invoice!.(%{due_date: ~D[2026-01-14]}), [{~D[2026-01-10], 50}, {~D[2026-01-17], 50}])
    pay!.(invoice!.(%{due_date: ~D[2026-02-14]}), [{~D[2026-02-04], 100}])

    {:ok, view, _html} = live(conn, ~p"/zarzadzanie/kontrahenci/#{counterparty.id}")
    refute has_element?(view, "#counterparty-payment-habit")

    # 2 days late: neither the money sent back later nor the correction's due date counts.
    third = invoice!.(%{due_date: ~D[2026-03-14]})
    pay!.(third, [{~D[2026-03-16], 100}, {~D[2026-03-30], -20}])

    invoice!.(%{
      due_date: ~D[2026-04-14],
      ksef_invoice_kind: :kor,
      corrected_invoice_id: third.id
    })

    {:ok, view, _html} = live(conn, ~p"/zarzadzanie/kontrahenci/#{counterparty.id}")
    assert has_element?(view, "#counterparty-payment-habit", "2 dni po terminie")
    assert has_element?(view, "#counterparty-payment-habit", "Po terminie: 2 z 3")

    # 20 days early: of the two middle values, 10 days early and 2 late, the later one shows.
    # A paid invoice without a due date is left out.
    pay!.(invoice!.(%{due_date: ~D[2026-05-14]}), [{~D[2026-04-24], 100}])
    pay!.(invoice!.(%{due_date: nil}), [{~D[2026-05-20], 100}])

    {:ok, view, _html} = live(conn, ~p"/zarzadzanie/kontrahenci/#{counterparty.id}")
    assert has_element?(view, "#counterparty-payment-habit", "2 dni po terminie")
    assert has_element?(view, "#counterparty-payment-habit", "Po terminie: 2 z 4")
  end

  defp current_scope(admin) do
    %Scope{actor: admin, tenant: admin.member.organization_id}
  end

  defp get_counterparty_by_email!(admin, email) do
    %{status: :all}
    |> Invoicing.list_counterparties!(scope: current_scope(admin))
    |> Enum.find(&(&1.email == email))
    |> Kernel.||(raise "expected counterparty with email #{inspect(email)} to exist")
  end
end
