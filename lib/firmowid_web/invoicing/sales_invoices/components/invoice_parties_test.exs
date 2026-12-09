defmodule FirmowidWeb.Invoicing.SalesInvoices.Components.InvoicePartiesTest do
  @moduledoc false
  use FirmowidWeb.ConnCase, async: true

  import Firmowid.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Counterparty
  alias Firmowid.Invoicing.CounterpartyThirdParty
  alias Firmowid.Invoicing.WizardState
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
