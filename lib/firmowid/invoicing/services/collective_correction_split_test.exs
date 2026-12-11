defmodule Firmowid.Invoicing.Services.CollectiveCorrectionSplitTest do
  @moduledoc false
  use ExUnit.Case, async: true

  alias Firmowid.Invoicing.Services.CollectiveCorrectionSplit

  defp d(value), do: Decimal.new(value)

  test "splits each group's net and VAT in proportion to the invoices' net in its rates" do
    invoices = [
      invoice(1, "100.00", "123.00"),
      invoice(2, "200.00", "246.00"),
      invoice(3, "300.00", "369.00")
    ]

    shares =
      CollectiveCorrectionSplit.split(invoices, %{
        net_groups: [%{rates: ["23", "22"], net: d("-60.00")}],
        groups: [%{rates: ["23", "22"], vat: d("-13.80")}]
      })

    assert Enum.map(shares, & &1.net) == [d("-10.00"), d("-20.00"), d("-30.00")]
    assert Enum.map(shares, & &1.vat) == [d("-2.30"), d("-4.60"), d("-6.90")]
    assert Enum.map(shares, & &1.gross) == [d("-12.30"), d("-24.60"), d("-36.90")]
    assert shares |> Enum.map(& &1.net) |> Enum.reduce(&Decimal.add/2) == d("-60.00")
    assert shares |> Enum.map(& &1.vat) |> Enum.reduce(&Decimal.add/2) == d("-13.80")
  end

  test "rounds with the largest remainder so the shares add up to the group exactly" do
    invoices = [
      invoice(1, "1.00", "1.23"),
      invoice(2, "1.00", "1.23"),
      invoice(3, "1.00", "1.23")
    ]

    shares =
      CollectiveCorrectionSplit.split(invoices, %{
        net_groups: [%{rates: ["23"], net: d("-10.00")}],
        groups: [%{rates: ["23"], vat: d("-2.30")}]
      })

    assert Enum.map(shares, & &1.net) == [d("-3.33"), d("-3.33"), d("-3.34")]
    assert shares |> Enum.map(& &1.net) |> Enum.reduce(&Decimal.add/2) == d("-10.00")
    assert shares |> Enum.map(& &1.gross) |> Enum.reduce(&Decimal.add/2) == d("-12.30")
  end

  test "falls back to gross totals when no invoice has net in the group" do
    invoices = [
      %{id: 1, items: [%{net_value: d("100.00"), vat_rate: "8"}], gross: d("108.00")},
      %{id: 2, items: [%{net_value: d("300.00"), vat_rate: "8"}], gross: d("324.00")}
    ]

    shares =
      CollectiveCorrectionSplit.split(invoices, %{
        net_groups: [%{rates: ["23"], net: d("-40.00")}],
        groups: [%{rates: ["23"], vat: d("-9.20")}]
      })

    assert Enum.map(shares, & &1.net) == [d("-10.00"), d("-30.00")]
    assert Enum.map(shares, & &1.vat) == [d("-2.30"), d("-6.90")]
  end

  defp invoice(id, net, gross) do
    %{id: id, items: [%{net_value: d(net), vat_rate: "23"}], gross: d(gross)}
  end
end
