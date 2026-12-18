defmodule FirmowidWeb.Onboarding.Views.IndustryTest do
  use FirmowidWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Firmowid.Core
  alias Firmowid.OnboardingFixtures

  @moduletag capture_log: true

  # What the stamp's timer sends the step when it has pressed.
  @go_on {:go_on, :industry}

  # A visitor who has opened the flow once, so the cookie with their token is in the connection.
  defp visitor do
    conn = get(build_conn(), "/rejestracja")
    {recycle(conn), get_session(conn, "onboarding_draft_token")}
  end

  defp start_draft(token, attrs) do
    OnboardingFixtures.onboarding_draft!(
      Map.merge(
        %{
          token: token,
          nip: "9991792098",
          name: "Acme Sp. z o.o.",
          address: "ul. Przykładowa 1, Warszawa",
          last_step: :company
        },
        attrs
      )
    )
  end

  test "an answer is saved, the stamp is pressed and the visitor goes on to the plan" do
    {conn, token} = visitor()
    draft = start_draft(token, %{})
    {:ok, view, _html} = live(conn, "/rejestracja/branza")

    view |> element("#industry-gastronomy") |> render_click()
    view |> element("#hourly-yes") |> render_click()
    view |> element("#vat button[phx-value-choice=exempt]") |> render_click()
    view |> element("#industry-form") |> render_submit()

    assert_patch(view, "/rejestracja/ksef", 2_000)

    {:ok, saved} = Core.get_onboarding_draft(token)
    assert saved.id == draft.id
    assert saved.industry == :gastronomy
    assert saved.bills_hourly
    refute saved.is_vat_payer
    assert saved.last_step == :industry
  end

  test "a company exempt from VAT says the kind of exemption, and the legal basis of the other kind is required" do
    {conn, token} = visitor()
    start_draft(token, %{})
    {:ok, view, _html} = live(conn, "/rejestracja/branza")

    refute has_element?(view, "#vat-exemption-type")
    view |> element("#industry-services") |> render_click()
    view |> element("#vat button[phx-value-choice=exempt]") |> render_click()
    assert has_element?(view, "#vat-exemption-type")
    refute has_element?(view, "#vat-exemption-basis")

    view |> form("#industry-form", %{vat_exemption_type: "other"}) |> render_change()
    assert has_element?(view, "#vat-exemption-basis")

    # Without the basis nothing is saved.
    view |> element("#industry-form") |> render_submit()
    assert has_element?(view, "#vat-exemption-basis-error")
    assert {:ok, %{vat_exemption_type: nil}} = Core.get_onboarding_draft(token)

    # Spaces alone are no basis either.
    view
    |> form("#industry-form", %{vat_exemption_type: "other", vat_exemption_basis: "   "})
    |> render_change()

    view |> element("#industry-form") |> render_submit()
    assert has_element?(view, "#vat-exemption-basis-error")
    assert {:ok, %{vat_exemption_type: nil}} = Core.get_onboarding_draft(token)

    view
    |> form("#industry-form", %{
      vat_exemption_type: "other",
      vat_exemption_basis: "Art. 43 ust. 1 pkt 19"
    })
    |> render_change()

    view |> element("#industry-form") |> render_submit()
    assert_patch(view, "/rejestracja/ksef", 2_000)

    assert {:ok,
            %{
              is_vat_payer: false,
              vat_exemption_type: :other,
              vat_exemption_basis: "Art. 43 ust. 1 pkt 19"
            }} =
             Core.get_onboarding_draft(token)

    # What was saved comes back after a reload.
    {:ok, view, _html} = live(conn, "/rejestracja/branza")
    assert has_element?(view, ~s(#vat-exemption-type option[value="other"][selected]))
    assert has_element?(view, ~s(#vat-exemption-basis[value="Art. 43 ust. 1 pkt 19"]))
  end

  test "the industry the PKD suggests is chosen at first, and billing by the hour follows the industry until it is answered" do
    {conn, token} = visitor()
    start_draft(token, %{registry_snapshot: %{"activity" => "62.01.Z Programowanie"}})
    {:ok, view, html} = live(conn, "/rejestracja/branza")

    # A service PKD: services, billed by the hour, with the PKD named on the tile; the stamp is only a preview.
    assert has_element?(view, "#industry-services.border-teal-400", "62.01.Z")
    assert has_element?(view, "#hourly-yes.border-teal-400")
    assert html =~ "opacity-[.16]"
    refute has_element?(view, "#industry-form button[disabled]")

    view |> element("#industry-retail") |> render_click()
    assert has_element?(view, "#industry-retail.border-teal-400")
    assert has_element?(view, "#hourly-no.border-teal-400")

    # Once the visitor answers, another industry leaves the answer alone.
    view |> element("#hourly-yes") |> render_click()
    view |> element("#industry-gastronomy") |> render_click()
    assert has_element?(view, "#hourly-yes.border-teal-400")
  end

  test "a retail PKD chooses retail, and no PKD chooses services" do
    {conn, token} = visitor()
    start_draft(token, %{registry_snapshot: %{"activity" => "47.11.Z Sprzedaż detaliczna"}})
    {:ok, view, _html} = live(conn, "/rejestracja/branza")
    assert has_element?(view, "#industry-retail.border-teal-400", "47.11.Z")
    assert has_element?(view, "#hourly-no.border-teal-400")

    {conn, token} = visitor()
    start_draft(token, %{})
    {:ok, view, _html} = live(conn, "/rejestracja/branza")
    assert has_element?(view, "#industry-services.border-teal-400")
    refute has_element?(view, "#industry-services", "PKD")
    assert has_element?(view, "#hourly-yes.border-teal-400")
  end

  test "a pressed industry stays pressed, another one chosen is a faint preview until it is pressed" do
    {conn, token} = visitor()
    start_draft(token, %{industry: :services, last_step: :industry})
    {:ok, view, html} = live(conn, "/rejestracja/branza")
    refute html =~ "opacity-[.16]"

    assert view |> element("#industry-retail") |> render_click() =~ "opacity-[.16]"
    refute view |> element("#industry-services") |> render_click() =~ "opacity-[.16]"
  end

  test "VAT starts from what the register said, and a refresh brings the choices back" do
    {conn, token} = visitor()
    start_draft(token, %{is_vat_payer: false, industry: :retail, last_step: :industry})
    {:ok, view, _html} = live(conn, "/rejestracja/branza")

    assert has_element?(view, ~s(#vat button[phx-value-choice="exempt"][aria-pressed="true"]))
    assert has_element?(view, ~s(#industry-retail[aria-checked="true"]))
  end

  test "a visitor whose company step is not done goes back to it" do
    {conn, _token} = visitor()

    assert {:error, {:live_redirect, %{to: "/rejestracja/nip"}}} =
             live(conn, "/rejestracja/branza")

    assert {:error, {:live_redirect, %{to: "/rejestracja/nip"}}} = live(conn, "/rejestracja/plan")
  end

  test "back from the industry finds the NIP step as it was saved, and forward again the saved answers" do
    {conn, token} = visitor()

    start_draft(token, %{
      email: "biuro@example.com",
      industry: :gastronomy,
      bills_hourly: false,
      last_step: :industry
    })

    {:ok, view, _html} = live(conn, "/rejestracja/branza")

    view |> element("#industry-back") |> render_click()
    assert_patch(view, "/rejestracja/nip")
    assert has_element?(view, ~s(#nip[value="999 179 20 98"]))
    assert has_element?(view, ~s(#company-name[value="Acme Sp. z o.o."]))
    assert has_element?(view, "#company-card", "Acme")
    assert has_element?(view, ~s(#email[value="biuro@example.com"]))

    view |> element("#nip-form") |> render_submit()
    assert_patch(view, "/rejestracja/branza")
    assert has_element?(view, ~s(#industry-gastronomy[aria-checked="true"]))
    assert has_element?(view, ~s(#hourly-no[aria-checked="true"]))
  end

  test "the stamp's timer moves the visitor on to KSeF once, and not after they went back" do
    {conn, token} = visitor()
    start_draft(token, %{email: "biuro@example.com"})
    {:ok, view, _html} = live(conn, "/rejestracja/branza")

    view |> element("#industry-form") |> render_submit()
    assert_patch(view, "/rejestracja/ksef", 1_000)
    assert has_element?(view, "#step-ksef")

    # Stamped again, the visitor goes back before the timer fires: the timer leaves them on the NIP step.
    view |> element("#ksef-back") |> render_click()
    assert_patch(view, "/rejestracja/branza")
    view |> element("#industry-form") |> render_submit()
    view |> element("#industry-back") |> render_click()
    assert_patch(view, "/rejestracja/nip")

    send(view.pid, @go_on)
    assert has_element?(view, "#step-company")
  end

  test "the plan step is open once the bank step is behind" do
    {conn, token} = visitor()
    start_draft(token, %{industry: :services, last_step: :bank})
    {:ok, view, _html} = live(conn, "/rejestracja/plan")

    assert has_element?(view, "#plan-back")
    view |> element("#plan-continue") |> render_click()
    assert {:ok, %{last_step: :plan}} = Core.get_onboarding_draft(token)
  end
end
