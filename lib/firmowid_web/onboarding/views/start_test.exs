defmodule FirmowidWeb.Onboarding.Views.StartTest do
  @moduledoc "The welcome screen of the sign-up flow, and where the addresses of the steps lead a visitor."

  use FirmowidWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Firmowid.OnboardingFixtures

  @moduletag capture_log: true

  # The steps follow the account: whoever opens them is logged in already.
  defp visitor_conn, do: log_in_user(build_conn(), Firmowid.AccountsFixtures.user_without_company_fixture())

  # A visitor who has opened the flow once, so the cookie with their token is in the connection.
  defp visitor do
    conn = get(visitor_conn(), "/rejestracja/start")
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
          legal_form: :limited_company,
          is_vat_payer: true,
          email: "biuro@example.com",
          last_step: :company
        },
        attrs
      )
    )
  end

  test "a new visitor chooses between setting up a company and joining a team" do
    {:ok, view, _html} = live(visitor_conn(), "/rejestracja/start")

    view |> element("#start-company") |> render_click()
    assert_patch(view, "/rejestracja/nip")
    assert has_element?(view, "#nip-form")

    {:ok, view, _html} = live(visitor_conn(), "/rejestracja/start")

    view |> element("#start-team") |> render_click()
    assert_patch(view, "/rejestracja/zespol")
    assert has_element?(view, "#team-form")
  end

  test "a visitor with a draft sees its company on the card and picks up at the step they reached" do
    {conn, token} = visitor()
    start_draft(token, %{})
    {:ok, view, _html} = live(conn, "/rejestracja/start")

    assert has_element?(view, "#company-card", "Acme")

    view |> element("#start-company") |> render_click()
    assert_patch(view, "/rejestracja/ksef")
    assert has_element?(view, "#step-ksef")
    assert has_element?(view, "#company-card", "Acme")
  end

  test "the address of a later step leads a visitor to the step they reached" do
    {conn, token} = visitor()

    # No draft: the NIP step, wherever they aim.
    for path <- ~w(/rejestracja/ksef /rejestracja/bank) do
      assert {:error, {:live_redirect, %{to: "/rejestracja/nip"}}} = live(conn, path), path
    end

    # A draft that got through the NIP only: the KSeF step.
    start_draft(token, %{})

    for path <- ~w(/rejestracja/bank /rejestracja/plan) do
      assert {:error, {:live_redirect, %{to: "/rejestracja/ksef"}}} = live(conn, path), path
    end
  end

  test "a reload keeps the step and the card on every step after the account" do
    {conn, token} = visitor()

    start_draft(token, %{
      industry: :services,
      ksef_state: :skipped,
      bank_state: :skipped,
      last_step: :bank
    })

    for {path, step} <- [
          {"/rejestracja/start", "#step-start"},
          {"/rejestracja/nip", "#step-company"},
          {"/rejestracja/ksef", "#step-ksef"},
          {"/rejestracja/plan", "#step-plan"}
        ] do
      {:ok, view, _html} = live(conn, path)
      assert has_element?(view, step), path
      assert has_element?(view, "#company-card", "Acme"), path
    end
  end
end
