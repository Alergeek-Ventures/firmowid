defmodule FirmowidWeb.Onboarding.Views.KsefTest do
  @moduledoc "The KSeF step of the sign-up flow: skipping, going on while it connects, and the answer of KSeF."

  use FirmowidWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Firmowid.Core

  @moduletag capture_log: true

  defp draft_at_ksef do
    conn = get(build_conn(), "/rejestracja")
    token = get_session(conn, "onboarding_draft_token")

    draft =
      Core.start_onboarding_draft!(%{
        token: token,
        nip: "9991792098",
        name: "Acme Sp. z o.o.",
        address: "ul. Przykładowa 1, Warszawa",
        legal_form: :limited_company,
        is_vat_payer: true,
        email: "biuro@example.com",
        industry: :services,
        bills_hourly: false,
        last_step: :industry
      })

    {recycle(conn), token, draft}
  end

  # What KSeF's answer does to the draft, whichever process wrote it.
  defp answer(view, draft, attrs) do
    Ash.Seed.update!(draft, attrs)
    send(view.pid, {:onboarding_draft_changed, %{id: draft.id}})
  end

  test "the instructions link to the Trusted Profile and to KSeF, in a new tab, as the old first steps did" do
    {conn, _token, _draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")

    assert has_element?(
             view,
             ~s(#ksef-request-form a[href="https://podpis.gov.pl/podpisz-dokument-elektronicznie/"][target=_blank][rel="noopener noreferrer"])
           )

    assert has_element?(view, "#download-ksef-request")

    view |> element("#ksef-tab-certificate") |> render_click()

    assert has_element?(
             view,
             ~s(#ksef-certificate-form a[href="https://ap.ksef.mf.gov.pl/web/"][target=_blank][rel="noopener noreferrer"])
           )
  end

  test "not now marks the step skipped and the bank follows with no KSeF stamp" do
    {conn, token, _draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")
    assert has_element?(view, "#ksef-request-form")

    view |> element("#ksef-skip") |> render_click()
    assert_patch(view, "/rejestracja/bank")

    assert {:ok, %{ksef_state: :skipped, last_step: :ksef}} = Core.get_onboarding_draft(token)
    {:ok, _bank, html} = live(conn, "/rejestracja/bank")
    refute html =~ "stamp-press"
  end

  test "while KSeF connects the visitor goes on, and the stamp comes by itself when it answers" do
    {conn, token, draft} = draft_at_ksef()
    Ash.Seed.update!(draft, %{ksef_state: :connecting})
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")

    assert has_element?(view, "#ksef-next")
    view |> element("#ksef-next") |> render_click()
    assert_patch(view, "/rejestracja/bank")
    assert {:ok, %{ksef_state: :connecting, last_step: :ksef}} = Core.get_onboarding_draft(token)

    {:ok, ksef, _html} = live(conn, "/rejestracja/ksef")
    answer(ksef, draft, %{ksef_state: :connected})
    assert render(ksef) =~ "stamp-press"
    assert_patch(ksef, "/rejestracja/bank", 2_000)
  end

  test "a refusal from KSeF is told on the step, and a new try is open" do
    {conn, _token, draft} = draft_at_ksef()
    {:ok, view, _html} = live(conn, "/rejestracja/ksef")

    answer(view, draft, %{ksef_state: :failed, ksef_failure: :invalid_credentials})
    assert has_element?(view, "#ksef-notice[data-kind=error]")
    refute has_element?(view, "#ksef-next")
  end
end
