defmodule FirmowidWeb.Onboarding.Views.PlanTest do
  @moduledoc "The plan step of the sign-up flow: what the Free plan includes comes from the plans catalog."

  use FirmowidWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Firmowid.Billing.PlanCatalog
  alias Firmowid.Core

  @moduletag capture_log: true

  test "the limits of the Free plan are the catalogs, worded as in Figma" do
    conn = get(build_conn(), "/rejestracja")
    token = get_session(conn, "onboarding_draft_token")

    Core.start_onboarding_draft!(%{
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
