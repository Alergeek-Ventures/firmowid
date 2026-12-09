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
