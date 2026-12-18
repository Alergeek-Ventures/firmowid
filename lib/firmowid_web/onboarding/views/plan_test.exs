defmodule FirmowidWeb.Onboarding.Views.PlanTest do
  @moduledoc "The plan step of the sign-up flow: what the Free plan includes comes from the plans catalog."

  use FirmowidWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Firmowid.AccountsFixtures
  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core
  alias Firmowid.OnboardingFixtures

  @moduletag capture_log: true

  # A visitor who has opened the flow, with a draft that got through the bank step.
  defp visitor_at_plan(conn, attrs \\ %{}) do
    conn = get(conn, "/rejestracja")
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
          bills_hourly: false,
          last_step: :bank
        },
        attrs
      )
    )

    {recycle(conn), token}
  end

  defp organizations_with(nip), do: Enum.filter(Core.list_organizations!(authorize?: false), &(&1.nip == nip))

  test "a visitor without an account goes on from the plan to the login" do
    {conn, token} = visitor_at_plan(build_conn())
    {:ok, view, _html} = live(conn, "/rejestracja/plan")

    view |> element("#plan-continue") |> render_click()

    assert_redirect(view, "/rejestracja/zaloguj")
    assert {:ok, %{last_step: :plan}} = Core.get_onboarding_draft(token)
  end

  test "a signed-in account whose draft misses an answer founds no company and stays on the plan" do
    user = AccountsFixtures.user_fixture()
    {conn, token} = visitor_at_plan(log_in_user(build_conn(), user), %{industry: nil})
    {:ok, view, _html} = live(conn, "/rejestracja/plan")

    html = view |> element("#plan-continue") |> render_click()

    assert html =~ "Nie udało się założyć firmy."
    assert has_element?(view, "#step-plan")
    assert organizations_with("9991792098") == []
    assert {:ok, %{}} = Core.get_onboarding_draft(token)
  end

  test "the limits of the Free plan are the catalogs, worded as in Figma" do
    conn = get(build_conn(), "/rejestracja")
    token = get_session(conn, "onboarding_draft_token")

    OnboardingFixtures.onboarding_draft!(%{
      token: token,
      nip: "9991792098",
      name: "Acme Sp. z o.o.",
      address: "ul. Przykładowa 1, Warszawa",
      is_vat_payer: true,
      email: "biuro@example.com",
      industry: :services,
      bills_hourly: false,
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
