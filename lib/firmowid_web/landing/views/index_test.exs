defmodule FirmowidWeb.Landing.Views.IndexTest do
  use FirmowidWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Firmowid"
  end

  test "the open-source page links the guide on self-hosting", %{conn: conn} do
    html = conn |> get(~p"/open-source") |> html_response(200)

    assert html =~ ~s(href="/poradnik/ksef-self-hosted")
  end

  test "the navbar keeps the trial, the phone menu has what the bar has no room for", %{
    conn: conn
  } do
    page = conn |> get(~p"/cennik") |> html_response(200) |> LazyHTML.from_document()

    assert ["Wypróbuj"] ==
             page
             |> LazyHTML.query(~s(#landing-navbar a[data-landing-cta="navbar_trial"]))
             |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

    assert ["/zaloguj", "/ksef", "/cennik", "/funkcje"] ==
             page |> LazyHTML.query("#landing-menu a") |> LazyHTML.attribute("href")

    assert ["pl", "en", "uk"] ==
             page |> LazyHTML.query("#landing-menu button") |> LazyHTML.attribute("value")
  end

  test "the bar and the feature pages name their sign-up, login, demo and GitHub links", %{
    conn: conn
  } do
    names = fn path, selector ->
      conn
      |> get(path)
      |> html_response(200)
      |> LazyHTML.from_document()
      |> LazyHTML.query(~s([data-landing-page="true"] #{selector}))
      |> LazyHTML.attribute("data-landing-cta")
    end

    assert ["navbar_login", "navbar_login"] == names.(~p"/cennik", ~s(a[href="/zaloguj"]))
    assert "github" in names.(~p"/cennik", "#landing-navbar a")

    assert "feature_register" in names.("/funkcje/bank", "main a")
    assert "feature_demo_booking" in names.("/funkcje/bank", "main a")
    assert "feature_plugin" in names.("/funkcje/chatgpt", "main a")
  end
end
