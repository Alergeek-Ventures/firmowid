defmodule FirmowidWeb.Search.Views.PaletteTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Firmowid.FinancesFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Finances.Transaction
  alias Firmowid.Invoicing.CostInvoice

  test "finds a company's documents by scraps of their text, in the chosen kinds or in all", %{
    conn: conn
  } do
    for _ <- 1..60, do: Firmowid.Repo.query!("SELECT 1")
    user = admin_fixture()
    cost_invoice_fixture!(user, "Żółta Łódź", "FV/77/2026", "-1230.50")
    cost_invoice_fixture!(user, "Acme", "FV/78/2026", "-10.00")
    cost_invoice_fixture!(admin_fixture(), "Żółta Obca", "FV/79/2026", "-1230.50")
    transaction_fixture!(user, "Żółta Łódź", "Zapłata za FV/77/2026")

    {:ok, page, _html} = conn |> log_in_user(user) |> live(~p"/fakturowanie?filtr=faktury")
    search = open_search(page, user, ["sales", "costs"])

    # The list's kinds are chosen, and before a phrase their newest documents show.
    assert has_element?(search, "#app-search-kinds [aria-pressed=true]", "Zakupy")
    assert has_element?(search, "#app-search-costs a", "Acme")
    refute has_element?(search, "#app-search-transactions")

    type(search, "zolta 1 230,50 zł")
    assert has_element?(search, "#app-search-costs a", "FV/77/2026")
    refute has_element?(search, "#app-search-results a", "Acme")
    refute has_element?(search, "#app-search-results a", "Żółta Obca")

    # With the chosen kinds let go, the phrase is looked for everywhere.
    type(search, "fv/77")
    search |> element("#app-search-kinds button", "Sprzedaż") |> render_click()
    search |> element("#app-search-kinds button", "Zakupy") |> render_click()
    assert has_element?(search, "#app-search-costs a", "Żółta Łódź")
    assert has_element?(search, "#app-search-transactions a", "Zapłata za FV/77/2026")

    # Nothing of the chosen kind: the matches of the others are one click away.
    search |> element("#app-search-kinds button", "Zespół") |> render_click()
    assert has_element?(search, "#app-search-empty", "Nic nie pasuje do „fv/77”")
    search |> element("#app-search-empty button") |> render_click()
    assert has_element?(search, "#app-search-costs a", "Żółta Łódź")
  end

  test "offers a member only the kinds of records their role opens", %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    cost_invoice_fixture!(admin, "Acme", "FV/1/2026", "-10.00")
    transaction_fixture!(admin, "Acme", "FV/1/2026")

    seller = user_in_org_fixture(organization_id, %{role: :sales_invoicing})
    {:ok, page, _html} = conn |> log_in_user(seller) |> live(~p"/fakturowanie?filtr=faktury")
    search = open_search(page, seller, ["costs", "transactions"])
    type(search, "acme")

    refute has_element?(search, "#app-search-kinds button", ~r/Zakupy|Transakcje|Zespół/)
    refute has_element?(search, "#app-search-results a")

    employee = user_in_org_fixture(organization_id, %{role: :employee})
    {:ok, page, _html} = build_conn() |> log_in_user(employee) |> live(~p"/czasosledz")
    refute find_live_child(page, "search-#{organization_id}")
  end

  # The browser opens the window and tells the server, which reads the records.
  defp open_search(page, user, kinds) do
    search = find_live_child(page, "search-#{user.member.organization_id}")
    search |> element("#app-search") |> render_hook("open", %{"kinds" => kinds})
    render_async(search)
    search
  end

  defp type(search, phrase), do: search |> form("#app-search-form", szukaj: phrase) |> render_change()

  defp cost_invoice_fixture!(user, seller, number, amount) do
    Ash.Seed.seed!(CostInvoice, %{
      seller: seller,
      seller_display_name: seller,
      invoice_identifier: number,
      ksef_number: "KSEF-#{number}",
      issue_date: ~D[2026-01-10],
      amount: Money.new!("PLN", amount),
      organization_id: user.member.organization_id
    })
  end

  defp transaction_fixture!(user, creditor, title) do
    Ash.Seed.seed!(Transaction, %{
      transaction_id: "TX-#{title}",
      internal_transaction_id: "INT-#{title}",
      creditor_name: creditor,
      amount: Money.new!("PLN", "-1230.50"),
      booking_date: ~D[2026-01-12],
      value_date: ~D[2026-01-12],
      remittance_information_unstructured: title,
      bank_account_id: bank_account_fixture!(user).id,
      organization_id: user.member.organization_id
    })
  end
end
