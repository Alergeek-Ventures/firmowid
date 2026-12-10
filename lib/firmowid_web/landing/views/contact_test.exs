defmodule FirmowidWeb.Landing.Views.ContactTest do
  use FirmowidWeb.ConnCase, async: true

  test "the contact page gives the mailbox and links the company's own contact page", %{
    conn: conn
  } do
    html = conn |> get(~p"/kontakt") |> html_response(200)

    assert html =~ ~s(href="mailto:kontakt@firmowid.pl?subject=)
    assert html =~ ~s(href="https://alergeek.ventures/contact-details")
  end

  test "the footer links the contact page instead of the company's site", %{conn: conn} do
    html = conn |> get(~p"/cennik") |> html_response(200)

    assert html =~ ~s(href="/kontakt")
  end

  test "the footer has a link that opens the cookie banner again", %{conn: conn} do
    html = conn |> get(~p"/cennik") |> html_response(200)

    assert html =~ "data-cookie-settings"
  end
end
