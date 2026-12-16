defmodule FirmowidWeb.Onboarding.Views.IndustryTest do
  use FirmowidWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Firmowid.Core

  @moduletag capture_log: true

  # A visitor who has opened the flow once, so the cookie with their token is in the connection.
  defp visitor do
    conn = get(build_conn(), "/rejestracja")
    {recycle(conn), get_session(conn, "onboarding_draft_token")}
  end

  defp start_draft(token, attrs) do
    Core.start_onboarding_draft!(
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

  test "a pressed industry stays pressed, another one chosen is a faint preview until it is pressed" do
    {conn, token} = visitor()
    start_draft(token, %{industry: :services, last_step: :industry})
    {:ok, view, html} = live(conn, "/rejestracja/branza")
    refute html =~ "opacity-[.16]"

    assert view |> element("#industry-retail") |> render_click() =~ "opacity-[.16]"
    refute view |> element("#industry-services") |> render_click() =~ "opacity-[.16]"
  end

  test "without an industry the step cannot be passed" do
    {conn, token} = visitor()
    start_draft(token, %{})
    {:ok, view, _html} = live(conn, "/rejestracja/branza")

    assert has_element?(view, "#industry-form button[type=submit][disabled]")
    view |> element("#industry-form") |> render_submit()

    assert {:ok, %{industry: nil, last_step: :company}} = Core.get_onboarding_draft(token)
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

  test "the plan step is open once the bank step is behind" do
    {conn, token} = visitor()
    start_draft(token, %{industry: :services, last_step: :bank})
    {:ok, view, _html} = live(conn, "/rejestracja/plan")

    assert has_element?(view, "#plan-back")
    view |> element("#plan-continue") |> render_click()
    assert {:ok, %{last_step: :plan}} = Core.get_onboarding_draft(token)
  end
end
