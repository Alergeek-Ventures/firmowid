defmodule FirmowidWeb.Landing.Views.DataProcessingTermsTest do
  use FirmowidWeb.ConnCase, async: false

  alias FirmowidWeb.Landing.Utilities.DataProcessingTerms

  setup do
    previous = Application.fetch_env(:firmowid, :integrations_page_published)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:firmowid, :integrations_page_published, value)
        :error -> Application.delete_env(:firmowid, :integrations_page_published)
      end
    end)
  end

  test "the page is hidden until the legal texts publish it, then lists the sub-processors", %{
    conn: conn
  } do
    Application.put_env(:firmowid, :integrations_page_published, false)

    assert_error_sent 404, fn -> get(conn, ~p"/zasady-powierzenia") end
    refute build_conn() |> get(~p"/sitemap.xml") |> response(200) =~ "/zasady-powierzenia"
    refute build_conn() |> get(~p"/cennik") |> html_response(200) =~ "/zasady-powierzenia"

    Application.put_env(:firmowid, :integrations_page_published, true)

    html = build_conn() |> get(~p"/zasady-powierzenia") |> html_response(200)

    assert html =~ DataProcessingTerms.title()
    assert html =~ "§9."

    for name <- ["OVH Sp. z o.o.", "OpenAI Ireland Ltd", "Stripe Payments Europe", "PostHog Inc."] do
      assert html =~ name
    end

    refute html =~ "GoCardless SAS, 7 Rue"
    assert build_conn() |> get(~p"/sitemap.xml") |> response(200) =~ "/zasady-powierzenia"
    assert build_conn() |> get(~p"/cennik") |> html_response(200) =~ "/zasady-powierzenia"
  end
end
