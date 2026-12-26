defmodule FirmowidMcp.GuestTest do
  @moduledoc "Checks that the server for people without an account serves only its public tools and can be turned off."
  # The setting is global.
  use FirmowidWeb.ConnCase, async: false

  test "without an account only the public tools are listed and answer", %{conn: conn} do
    Cachex.put(:ksef, :announcements, {:ok, []})
    on_exit(fn -> Cachex.del(:ksef, :announcements) end)

    assert %{"result" => %{"tools" => tools}} =
             conn |> request("tools/list") |> json_response(200)

    assert tools |> Enum.map(& &1["name"]) |> Enum.sort() == [
             "get_ksef_outage_status",
             "prepare_transfers"
           ]

    assert %{"result" => %{"isError" => false, "structuredContent" => answer}} =
             conn
             |> call("get_ksef_outage_status", %{"input" => %{"issue_date" => "2027-01-11"}})
             |> json_response(200)

    assert %{
             "announced_now" => "no_outage_now",
             "invoice" => %{"last_day_to_send" => "2027-01-12"}
           } = answer

    assert %{"error" => %{"message" => "Tool not found: list_sales_invoices"}} =
             conn |> call("list_sales_invoices", %{}) |> json_response(200)
  end

  test "without the Ministry's service the answer keeps the ordinary deadline", %{conn: conn} do
    Cachex.put(:ksef, :announcements, {:error, :unavailable})
    on_exit(fn -> Cachex.del(:ksef, :announcements) end)

    assert %{"result" => %{"structuredContent" => answer}} =
             conn
             |> call("get_ksef_outage_status", %{"input" => %{"issue_date" => "2027-01-11"}})
             |> json_response(200)

    assert %{"announced_now" => "unknown", "invoice" => %{"last_day_to_send" => "2027-01-12"}} =
             answer
  end

  test "a batch is refused and the turned off server does not exist", %{conn: conn} do
    assert conn
           |> post_json([%{"jsonrpc" => "2.0", "id" => 1, "method" => "tools/list"}])
           |> response(400)

    assert conn
           |> put_req_header("content-type", "application/json")
           |> post("/mcp-bez-konta?_json[]=a&_json[]=b", "{}")
           |> response(400)

    Application.put_env(:firmowid, :guest_tools_enabled, false)
    on_exit(fn -> Application.put_env(:firmowid, :guest_tools_enabled, true) end)

    assert conn |> request("tools/list") |> response(404)
  end

  defp call(conn, tool, arguments), do: request(conn, "tools/call", %{"name" => tool, "arguments" => arguments})

  defp request(conn, method, params \\ %{}),
    do: post_json(conn, %{"jsonrpc" => "2.0", "id" => 1, "method" => method, "params" => params})

  defp post_json(conn, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> put_req_header("accept", "application/json, text/event-stream")
    |> put_req_header("mcp-protocol-version", "2025-03-26")
    |> post("/mcp-bez-konta", Jason.encode!(body))
  end
end
