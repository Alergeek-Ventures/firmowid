defmodule FirmowidWeb.Invoicing.SalesInvoices.Components.InvoicePartiesTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.CounterpartyThirdParty
  alias Firmowid.Invoicing.SalesInvoiceThirdParty
  alias Firmowid.Invoicing.WizardState
  alias Firmowid.InvoicingFixtures
  alias Firmowid.Scope

  # Made-up NIPs with valid check digits.
  @municipality_nip "1234563218"
  @school_nip "7654321011"

  test "a school picked as the buyer goes on the invoice as a unit of its municipality", %{
    conn: conn
  } do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = %Scope{actor: admin, tenant: organization_id}

    municipality = counterparty!(organization_id, "Gmina Przykładowo", @municipality_nip)
    school = counterparty!(organization_id, "Szkoła Podstawowa nr 5", @school_nip)
    nursery = counterparty!(organization_id, "Przedszkole nr 2", nil)

    Ash.Seed.seed!(
      CounterpartyThirdParty,
      %{
        organization_id: organization_id,
        buyer_id: municipality.id,
        party_id: school.id,
        role: :local_government_unit
      },
      tenant: organization_id
    )

    draft = WizardState.create!(%{organization_id: organization_id}, scope: scope)

    {:ok, view, _html} =
      conn |> log_in_user(admin) |> live(~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1")

    # The school is the buyer for now: the municipality is suggested, and nothing is added on its own.
    view
    |> element("#party-results button[phx-value-counterparty_id='#{school.id}']")
    |> render_click()

    assert has_element?(view, "#party-buyer", "Szkoła Podstawowa nr 5")
    assert has_element?(view, "#suggestion-unit", "Gmina Przykładowo")
    assert %{third_parties: []} = Invoicing.get_wizard_state!(draft.id, scope: scope)

    # Accepting the suggestion issues the invoice to the municipality and names the school its unit.
    view |> element("#suggestion-unit button[phx-click='accept_unit']") |> render_click()

    assert has_element?(view, "#party-buyer", "Gmina Przykładowo")
    assert has_element?(view, "#party-0", "Szkoła Podstawowa nr 5")

    # A unit without a NIP or an internal ID would not get the invoice in KSeF: the step waits.
    view |> element("#roles button[phx-value-id='local_government_unit']") |> render_click()
    view |> element("#party-results button[phx-value-id='#{nursery.id}']") |> render_click()

    assert has_element?(view, "#parties-summary button[phx-click='next'][disabled]")

    view |> element("#party-1 button[phx-click='remove_party']") |> render_click()
    view |> element("#parties-summary button[phx-click='next']") |> render_click()
    assert_patch(view)

    municipality_id = municipality.id
    school_id = school.id

    assert %{
             counterparty_id: ^municipality_id,
             buyer_id: @municipality_nip,
             third_parties: [
               %{role: :local_government_unit, counterparty_id: ^school_id, tax_id: @school_nip}
             ]
           } = Invoicing.get_wizard_state!(draft.id, scope: scope)
  end

  test "Enter in the search picks the first counterparty as the buyer", %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = %Scope{actor: admin, tenant: organization_id}

    counterparty!(organization_id, "Gmina Przykładowo", @municipality_nip)
    counterparty!(organization_id, "Szkoła Podstawowa nr 5", @school_nip)
    draft = WizardState.create!(%{organization_id: organization_id}, scope: scope)

    {:ok, view, _html} =
      conn |> log_in_user(admin) |> live(~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1")

    view |> form("#party-search", %{q: "Gmina"}) |> render_change()
    view |> form("#party-search", %{q: "Gmina"}) |> render_submit()

    assert has_element?(view, "#party-buyer", "Gmina Przykładowo")
    assert %{buyer_id: @municipality_nip} = Invoicing.get_wizard_state!(draft.id, scope: scope)
  end

  test "a party's change goes to its counterparty once confirmed, or stays on the invoice", %{
    conn: conn
  } do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = %Scope{actor: admin, tenant: organization_id}

    municipality = counterparty!(organization_id, "Gmina Przykładowo", @municipality_nip)
    school = counterparty!(organization_id, "Szkoła Podstawowa nr 5", @school_nip)

    Ash.Seed.seed!(
      CounterpartyThirdParty,
      %{
        organization_id: organization_id,
        buyer_id: municipality.id,
        party_id: school.id,
        role: :local_government_unit
      },
      tenant: organization_id
    )

    draft = WizardState.create!(%{organization_id: organization_id}, scope: scope)

    {:ok, view, _html} =
      conn |> log_in_user(admin) |> live(~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1")

    view
    |> element("#party-results button[phx-value-counterparty_id='#{municipality.id}']")
    |> render_click()

    view |> element("#suggested button[phx-click='add_relation']") |> render_click()

    # The switch is off: the save waits for a confirmation and nothing changes before it.
    view |> element("#party-0 button[phx-click='edit']") |> render_click()
    view |> form("#party-form-0", party: %{address: "ul. Nowa 7"}) |> render_submit()

    assert has_element?(view, "#party-confirm", "Szkoła Podstawowa nr 5")

    assert Counterparty.get!(school.id, scope: scope).address ==
             "ul. Szkolna 5, 00-005 Przykładowo"

    view |> element("#party-confirm-save") |> render_click()

    refute has_element?(view, "#party-confirm")
    assert Counterparty.get!(school.id, scope: scope).address == "ul. Nowa 7"

    assert %{third_parties: [%{address: "ul. Nowa 7"}]} =
             Invoicing.get_wizard_state!(draft.id, scope: scope)

    # Switched on: the change stays on this invoice, without asking.
    view |> element("#party-0 button[phx-click='edit']") |> render_click()

    view
    |> form("#party-form-0", party: %{address: "ul. Inna 9", only_here: "true"})
    |> render_submit()

    refute has_element?(view, "#party-confirm")
    assert Counterparty.get!(school.id, scope: scope).address == "ul. Nowa 7"

    assert %{third_parties: [%{address: "ul. Inna 9"}]} =
             Invoicing.get_wizard_state!(draft.id, scope: scope)
  end

  test "a party of the buyer's earlier invoice is suggested and added on a click", %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = %Scope{actor: admin, tenant: organization_id}

    municipality = counterparty!(organization_id, "Gmina Przykładowo", @municipality_nip)
    school = counterparty!(organization_id, "Szkoła Podstawowa nr 5", @school_nip)

    earlier =
      InvoicingFixtures.seed_sales_invoice!(
        %{
          invoice_number: "FV/1/2026",
          issue_date: Date.utc_today(),
          sale_date: Date.utc_today(),
          due_date: Date.utc_today(),
          payment_method: :cash,
          invoice_type: :poland,
          currency: "PLN",
          seller_nip: "1234563218",
          seller_display_name: "Sprzedawca",
          seller_address: "ul. Testowa 1, 00-001 Warszawa",
          counterparty_id: municipality.id,
          buyer_type: :company,
          buyer_id: @municipality_nip,
          buyer_full_name: "Gmina Przykładowo",
          buyer_address: "ul. Ratuszowa 1",
          buyer_country: "PL",
          sales_invoice_items: [
            %{
              name: "Usługa",
              quantity: Decimal.new(1),
              unit: "szt.",
              unit_price: Decimal.new(100)
            }
          ]
        },
        scope: scope
      )

    Ash.Seed.seed!(
      SalesInvoiceThirdParty,
      %{
        organization_id: organization_id,
        sales_invoice_id: earlier.id,
        counterparty_id: school.id,
        index: 0,
        role: :local_government_unit,
        type: :company,
        country: "PL",
        tax_id: @school_nip,
        full_name: "Szkoła Podstawowa nr 5"
      },
      tenant: organization_id
    )

    draft = WizardState.create!(%{organization_id: organization_id}, scope: scope)

    {:ok, view, _html} =
      conn |> log_in_user(admin) |> live(~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1")

    view
    |> element("#party-results button[phx-value-counterparty_id='#{municipality.id}']")
    |> render_click()

    # Suggested, and not on the invoice until it is clicked.
    assert has_element?(view, "#suggested", "Szkoła Podstawowa nr 5")
    assert %{third_parties: []} = Invoicing.get_wizard_state!(draft.id, scope: scope)

    view |> element("#suggested button[phx-click='add_history']") |> render_click()

    assert has_element?(view, "#party-0", "Szkoła Podstawowa nr 5")
    refute has_element?(view, "#suggested")
    school_id = school.id

    assert %{
             third_parties: [
               %{role: :local_government_unit, counterparty_id: ^school_id, tax_id: @school_nip}
             ]
           } = Invoicing.get_wizard_state!(draft.id, scope: scope)
  end

  test "a party typed by hand states its country, and an EU VAT number goes without its prefix",
       %{conn: conn} do
    admin = admin_fixture()
    organization_id = admin.member.organization_id
    scope = %Scope{actor: admin, tenant: organization_id}

    municipality = counterparty!(organization_id, "Gmina Przykładowo", @municipality_nip)
    draft = WizardState.create!(%{organization_id: organization_id}, scope: scope)

    {:ok, view, _html} =
      conn |> log_in_user(admin) |> live(~p"/sprzedazowe?szkic_kreatora=#{draft.id}&krok=1")

    view
    |> element("#party-results button[phx-value-counterparty_id='#{municipality.id}']")
    |> render_click()

    view |> element("#add-manual-party") |> render_click()

    # A number of another country's structure is refused and nothing is saved.
    view
    |> form("#party-form-new",
      party: %{field: "payer", name: "Beispiel GmbH", country: "DE", identifier: "ATU12345678"}
    )
    |> render_submit()

    assert %{third_parties: []} = Invoicing.get_wizard_state!(draft.id, scope: scope)
    assert has_element?(view, "#party-form-new-identifier[aria-invalid='true']")

    view
    |> form("#party-form-new",
      party: %{
        field: "payer",
        name: "Beispiel GmbH",
        country: "DE",
        identifier: "DE 123 456 789",
        address: "Musterstrasse 1, 10115 Berlin"
      }
    )
    |> render_submit()

    assert has_element?(view, "#party-0", "Beispiel GmbH")

    assert %{
             third_parties: [
               %{
                 role: :payer,
                 country: "DE",
                 tax_id: "123456789",
                 internal_id: nil,
                 counterparty_id: nil
               }
             ]
           } = Invoicing.get_wizard_state!(draft.id, scope: scope)
  end

  defp counterparty!(organization_id, name, tax_id) do
    Ash.Seed.seed!(
      Counterparty,
      %{
        organization_id: organization_id,
        type: :company,
        country: "PL",
        tax_id: tax_id,
        full_name: name,
        display_name: name,
        address: "ul. Szkolna 5, 00-005 Przykładowo"
      },
      tenant: organization_id
    )
  end
end
