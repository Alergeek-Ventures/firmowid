defmodule FirmowidWeb.Landing.Views.ContactTest do
  use FirmowidWeb.ConnCase, async: true

  test "the contact page gives both mailboxes and links the company's own contact page", %{
    conn: conn
  } do
    html = conn |> get(~p"/kontakt") |> html_response(200)

    assert html =~ ~s(href="mailto:kontakt@firmowid.pl?subject=)
    assert html =~ ~s(href="mailto:stanislaw@firmowid.pl")
    assert html =~ ~s(href="https://alergeek.ventures/contact-details")
  end

  test "the footer links the contact page instead of the company's site", %{conn: conn} do
    html = conn |> get(~p"/cennik") |> html_response(200)

    assert html =~ ~s(href="/kontakt")
  end
end
