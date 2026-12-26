defmodule FirmowidWeb.Management.Views.CounterpartiesTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Counterparty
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

  test "admin merges a suggested duplicate and deletes an unused counterparty", %{conn: conn} do
    admin = admin_fixture()
    conn = log_in_user(conn, admin)
    tenant = admin.member.organization_id
    seed = &Ash.Seed.seed!(Counterparty, Map.put(&1, :country, "PL"), tenant: tenant)
    kept = seed.(%{full_name: "Acme Sp. z o.o.", address: "Prosta 1"})

    duplicate =
      seed.(%{
        full_name: "ACME sp. z o.o.",
        tax_id: "5261040828",
        normalized_tax_id: "5261040828",
        is_different_mail_address: nil
      })

    {:ok, edited_meanwhile, _html} =
      live(conn, ~p"/zarzadzanie/kontrahenci/#{duplicate.id}/edycja")

    unused = seed.(%{full_name: "Beta S.A."})

    {:ok, list, _html} = live(conn, ~p"/zarzadzanie/kontrahenci")

    {:ok, merge, _html} =
      list |> element("#counterparty-duplicates a") |> render_click() |> follow_redirect(conn)

    # The one with the number is suggested to stay; the user keeps the other one.
    assert has_element?(merge, "input[type=radio][value='#{duplicate.id}'][checked]")

    merge
    |> form("#counterparty-merge-form", %{"merge" => %{"kept_id" => kept.id}})
    |> render_change()

    assert has_element?(merge, "#counterparty-merge-result", "5261040828")

    {:ok, page, _html} =
      merge |> form("#counterparty-merge-form") |> render_submit() |> follow_redirect(conn)

    assert has_element?(page, "h1", "Acme Sp. z o.o.")

    {:ok, old, _html} = live(conn, ~p"/zarzadzanie/kontrahenci/#{duplicate.id}")
    assert has_element?(old, "a[href^='/zarzadzanie/kontrahenci/#{kept.id}']", "Acme Sp. z o.o.")
    refute has_element?(old, "button[phx-click='unarchive_counterparty']")

    edited_meanwhile |> form("#counterparty-form") |> render_submit()
    assert_redirect(edited_meanwhile, ~p"/zarzadzanie/kontrahenci/#{duplicate.id}")

    {:ok, card, _html} = live(conn, ~p"/zarzadzanie/kontrahenci/#{unused.id}")

    {:ok, edited_meanwhile, _html} = live(conn, ~p"/zarzadzanie/kontrahenci/#{unused.id}/edycja")

    {:ok, list, _html} =
      card
      |> element("#delete-counterparty-modal button[phx-click='delete_counterparty']")
      |> render_click()
      |> follow_redirect(conn)

    assert has_element?(list, "#counterparties-list", "Acme Sp. z o.o.")
    refute has_element?(list, "#counterparties-list", "Beta S.A.")
    refute has_element?(list, "#counterparty-duplicates")

    edited_meanwhile |> form("#counterparty-form") |> render_submit()
    assert_redirect(edited_meanwhile, ~p"/zarzadzanie/kontrahenci")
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
