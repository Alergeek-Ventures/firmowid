defmodule FirmowidWeb.Landing.Views.IntegrationsTest do
  use FirmowidWeb.ConnCase, async: false

  alias FirmowidWeb.Landing.Utilities.Integrations

  setup do
    previous = Application.fetch_env(:firmowid, :integrations_page_published)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:firmowid, :integrations_page_published, value)
        :error -> Application.delete_env(:firmowid, :integrations_page_published)
      end
    end)
  end

  test "the page is hidden until the legal texts publish it, then names every integration", %{
    conn: conn
  } do
    Application.put_env(:firmowid, :integrations_page_published, false)

    assert_error_sent 404, fn -> get(conn, ~p"/integracje") end
    refute build_conn() |> get(~p"/sitemap.xml") |> response(200) =~ "/integracje"

    Application.put_env(:firmowid, :integrations_page_published, true)

    html = build_conn() |> get(~p"/integracje") |> html_response(200)

    assert html =~ Integrations.title()

    for entry <- Integrations.entries() do
      assert html =~ entry.name |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
    end

    assert build_conn() |> get(~p"/sitemap.xml") |> response(200) =~ "/integracje"
  end
end
