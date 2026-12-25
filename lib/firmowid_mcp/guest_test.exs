defmodule FirmowidMcp.GuestTest do
  @moduledoc "Checks that a pro forma made without an account adds up and survives in its link."
  use ExUnit.Case, async: true

  import Plug.Conn

  alias AshAi.Mcp.Router
  alias FirmowidMcp.Guest
  alias FirmowidWeb.Guest.Utilities.Navigation, as: GuestNavigation

  @pro_forma %{
    "number" => "PF 1/12/2026",
    "issue_date" => "2026-12-28",
    "due_date" => "2027-01-11",
    "seller_name" => "Pracownia Modrzew",
    "seller_nip" => "677-001-23-44",
    "seller_address" => "ul. Leśna 1, 30-001 Kraków",
    "seller_account_number" => "11 1140 2004 0000 3002 1234 5678",
    "buyer_name" => "Studio Trzy Okna sp. z o.o.",
    "buyer_nip" => "1111111111",
    "buyer_address" => "ul. Polna 2, 00-001 Warszawa",
    "items" => [
      %{"name" => "Projekt logo", "quantity" => "1", "unit_price" => "2000"},
      %{"name" => "Wizytówki", "quantity" => "3", "unit_price" => "33.33", "vat_rate" => "8"}
    ]
  }

  test "the total is right and the link carries the whole pro forma" do
    assert {false, text} = create(@pro_forma)
    assert %{"page" => page, "total_to_pay" => total} = Jason.decode!(text)

    # 2000.00 + 23% and 99.99 + 8%, the VAT of each rate rounded once.
    assert %{"amount" => "2567.99", "currency" => "PLN"} = total

    assert {:ok, guest} = page |> String.split("/") |> List.last() |> GuestNavigation.fetch()
    assert guest.seller_nip == "6770012344"
    assert guest.seller_account_number == "PL11114020040000300212345678"
    assert guest.due_date == ~D[2027-01-11]
    assert [%{name: "Projekt logo"}, %{vat_rate: "8"}] = guest.items
  end

  test "a wrong tax ID is refused with the field it is in" do
    assert {true, text} = create(%{@pro_forma | "buyer_nip" => "1111111112"})
    assert text =~ "buyer_nip"
  end

  test "an unknown currency and an absurd amount are refused" do
    assert {true, text} = create(Map.put(@pro_forma, "currency", "ABC"))
    assert text =~ "currency"

    for item <- [
          %{"quantity" => "1e3000", "unit_price" => "1"},
          %{"quantity" => "1", "unit_price" => "1e-3000"}
        ] do
      assert {true, text} = create(%{@pro_forma | "items" => [Map.put(item, "name", "x")]})
      assert text =~ "quantity" or text =~ "unit_price"
    end
  end

  test "a changed link opens nothing" do
    assert GuestNavigation.fetch("zmieniony") == :error
  end

  defp create(pro_forma) do
    conn =
      :post
      |> Plug.Test.conn("/", %{
        "jsonrpc" => "2.0",
        "id" => "guest",
        "method" => "tools/call",
        "params" => %{
          "name" => "create_pro_forma",
          "arguments" => %{"input" => %{"pro_forma" => pro_forma}}
        }
      })
      |> put_req_header("mcp-protocol-version", "2025-03-26")
      |> Router.call(Router.init(Guest.server_options()))

    assert conn.status == 200, conn.resp_body

    assert %{"isError" => error?, "content" => [%{"text" => text}]} =
             Jason.decode!(conn.resp_body)["result"]

    {error?, text}
  end
end
