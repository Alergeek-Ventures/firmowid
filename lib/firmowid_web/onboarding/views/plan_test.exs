defmodule FirmowidWeb.Onboarding.Views.PlanTest do
  @moduledoc "The plan step of the sign-up flow: what the Free plan includes comes from the plans catalog."

  use FirmowidWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Firmowid.AccountsFixtures
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core
  alias Firmowid.OnboardingFixtures

  @moduletag capture_log: true

  # The steps follow the account: whoever opens them is logged in already.
  defp visitor_conn, do: log_in_user(build_conn(), AccountsFixtures.user_without_company_fixture())

  # A visitor who has opened the flow, with a draft that got through the bank step.
  defp visitor_at_plan(conn, attrs) do
    conn = get(conn, "/rejestracja/start")
    token = get_session(conn, "onboarding_draft_token")

    OnboardingFixtures.onboarding_draft!(
      Map.merge(
        %{
          token: token,
          nip: "9991792098",
          name: "Acme Sp. z o.o.",
          address: "ul. Przykładowa 1, Warszawa",
          is_vat_payer: true,
          email: "biuro@example.com",
          industry: :services,
          last_step: :bank
        },
        attrs
      )
    )

    {recycle(conn), token}
  end

  defp organizations_with(nip), do: Enum.filter(Core.list_organizations!(authorize?: false), &(&1.nip == nip))

  test "a signed-in account whose draft misses an answer founds no company and stays on the plan" do
    user = AccountsFixtures.user_fixture()
    {conn, token} = visitor_at_plan(log_in_user(build_conn(), user), %{nip: nil})
    {:ok, view, _html} = live(conn, "/rejestracja/plan")

    html = view |> element("#plan-continue") |> render_click()

    assert html =~ "Nie udało się założyć firmy."
    assert has_element?(view, "#step-plan")
    assert organizations_with("9991792098") == []
    assert {:ok, %{}} = Core.get_onboarding_draft(token)
  end

  test "a second press of Continue, also from another window, founds one company" do
    {conn, _token} = visitor_at_plan(visitor_conn(), %{})
    {:ok, first, _html} = live(conn, "/rejestracja/plan")
    {:ok, second, _html} = live(conn, "/rejestracja/plan")

    first |> element("#plan-continue") |> render_click()

    assert {:error, {:redirect, %{to: "/"}}} =
             second |> element("#plan-continue") |> render_click()

    assert [_one] = organizations_with("9991792098")
  end

  test "the way back from the last screen shows the company, and another one is begun on purpose" do
    {conn, _token} = visitor_at_plan(visitor_conn(), %{})
    {:ok, view, _html} = live(conn, "/rejestracja/plan")
    view |> element("#plan-continue") |> render_click()

    assert {:error, {_kind, %{to: "/rejestracja/gotowe?firma=" <> _ = ready}}} =
             live(conn, "/rejestracja/nip")

    {:ok, view, _html} = live(conn, ready)
    # The company card counts the stamps it has: KSeF and the bank.
    assert has_element?(view, "[data-role=count]", "/2")

    {:ok, view, _html} = live(conn, "/rejestracja/start")
    view |> element("#start-company") |> render_click()
    assert_patch(view, "/rejestracja/nip?firma=nowa")
    assert has_element?(view, "#nip-form")
  end

  test "a connection that answers while the plan shows presses its stamp" do
    {conn, token} = visitor_at_plan(visitor_conn(), %{ksef_state: :connecting})
    {:ok, view, html} = live(conn, "/rejestracja/plan")
    refute html =~ "stamp-press"

    {:ok, draft} = Core.get_onboarding_draft(token)
    Ash.Seed.update!(draft, %{ksef_state: :connected})
    send(view.pid, {:onboarding_draft_changed, %{id: draft.id}})

    assert render(view) =~ "stamp-press"
  end

  test "the limits of the Free plan are the catalogs, worded as in Figma" do
    conn = get(visitor_conn(), "/rejestracja/start")
    token = get_session(conn, "onboarding_draft_token")

    OnboardingFixtures.onboarding_draft!(%{
      token: token,
      nip: "9991792098",
      name: "Acme Sp. z o.o.",
      address: "ul. Przykładowa 1, Warszawa",
      is_vat_payer: true,
      email: "biuro@example.com",
      industry: :services,
      last_step: :bank
    })

    {:ok, view, _html} = live(recycle(conn), "/rejestracja/plan")
    %{limits: limits, monthly_ocr_documents: ocr} = PlanCatalog.plan!(:free)

    assert has_element?(view, "dl div", "Użytkownicy")
    assert has_element?(view, "dl dd", Integer.to_string(limits.users))
    assert has_element?(view, "dl dd", "do #{limits.active_projects} projektów")
    assert has_element?(view, "dl dd", "#{ocr} miesięcznie")
  end
end
