defmodule FirmowidWeb.Landing.Views.LegalTextsTest do
  use FirmowidWeb.ConnCase, async: true

  alias Firmowid.Core.Terms
  alias FirmowidWeb.Landing.Utilities.PrivacyPolicy
  alias FirmowidWeb.Landing.Utilities.TermsOfService

  test "the Terms of Service show every section and the dates taken from the terms version", %{
    conn: conn
  } do
    html = conn |> get(~p"/regulamin") |> html_response(200)
    published = Date.from_iso8601!(Terms.version())

    assert html =~ TermsOfService.title()
    assert html =~ "§25."
    assert html =~ long_date(published)
    assert html =~ published |> Date.add(14) |> long_date()
  end

  test "the Privacy Policy shows every section, its tables and the terms version date", %{
    conn: conn
  } do
    html = conn |> get(~p"/polityka-prywatnosci") |> html_response(200)

    assert html =~
             PrivacyPolicy.title() |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

    assert html =~ "§13."
    assert html =~ "<table>"
    assert html =~ Terms.version() |> Date.from_iso8601!() |> long_date()
  end

  defp long_date(date) do
    Firmowid.Cldr.Date.to_string!(date,
      format: :long,
      locale: Gettext.get_locale(Firmowid.Gettext)
    )
  end
end
