defmodule FirmowidMcp.DemoTest do
  @moduledoc "Checks that the made-up company answers who is late without signing in."
  use ExUnit.Case, async: true

  import Plug.Conn

  alias AshAi.Mcp.Router
  alias Firmowid.LocalDate
  alias FirmowidMcp.Demo

  test "without signing in, only the two demo tools are there and they name who is late" do
    assert %{"tools" => tools} = call("tools/list", %{})

    assert tools |> Enum.map(& &1["name"]) |> Enum.sort() == [
             "list_sales_invoices",
             "list_transactions"
           ]

    assert %{"isError" => false, "content" => [%{"text" => text}]} =
             call("tools/call", %{
               "name" => "list_sales_invoices",
               "arguments" => %{"input" => %{"overdue_on" => Date.to_iso8601(LocalDate.today())}}
             })

    assert %{"notice" => "Dane przykładowe." <> _, "results" => invoices} = Jason.decode!(text)

    # The third buyer's invoice is past its due date too, but paid.
    assert invoices |> Enum.map(& &1["buyer_display_name"]) |> Enum.sort() ==
             ["Pracownia Modrzew", "Pracownia Modrzew", "Studio Trzy Okna"]
  end

  defp call(method, params) do
    conn =
      :post
      |> Plug.Test.conn("/", %{
        "jsonrpc" => "2.0",
        "id" => "demo",
        "method" => method,
        "params" => params
      })
      |> put_req_header("mcp-protocol-version", "2025-03-26")
      |> Router.call(Router.init(Demo.server_options()))

    assert conn.status == 200, conn.resp_body
    Jason.decode!(conn.resp_body)["result"]
  end
end
