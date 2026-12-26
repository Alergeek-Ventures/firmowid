defmodule Firmowid.Finances.ElixirFileTest do
  use ExUnit.Case, async: true

  alias Firmowid.Finances.BatchTransfer
  alias Firmowid.Finances.ElixirFile

  @payer %{
    name: "Biuro Cyfrowe sp. z o.o.",
    address: "ul. Marszałkowska 11/4, 00-624 Warszawa",
    account: "PL27 1140 2004 0000 3002 0135 5387"
  }
  @date ~D[2027-01-04]

  test "writes one line per transfer with the exact amount in grosze" do
    # Two invoices of one company stay two transfers, so that each payment can be matched.
    transfers = [transfer(%{}), transfer(%{amount: Money.new!(:PLN, "0.07"), title: "FV/2/2027"})]

    assert ElixirFile.encode(transfers, @payer, @date) ==
             ~s(110,20270104,123456,11402004,0,"27114020040000300201355387","93102000030000777788889999",) <>
               ~s("Biuro Cyfrowe sp. z o.o.||ul. Marszalkowska 11/4","Acme Sp. z o.o.",) <>
               ~s(0,10200003,"FV/1/2027","","","51"\r\n) <>
               ~s(110,20270104,7,11402004,0,"27114020040000300201355387","93102000030000777788889999",) <>
               ~s("Biuro Cyfrowe sp. z o.o.||ul. Marszalkowska 11/4","Acme Sp. z o.o.",) <>
               ~s(0,10200003,"FV/2/2027","","","51"\r\n)

    assert transfers |> BatchTransfer.total() |> Money.equal?(Money.new!(:PLN, "1234.63"))
  end

  test "writes Polish letters without marks and drops characters that delimit the format" do
    [_payer, recipient, title] =
      texts(%{
        recipient: "„Żółw”, Gęś | Jaźń & \"Łąka\"",
        title: "zażółć gęślą_jaźń\r\n110,FV/1"
      })

    assert recipient == "Zolw Ges Jazn Laka"
    assert title == "zazolc gesla-jazn 110 FV/1"
  end

  test "keeps a title of 140 characters whole, in lines of 35" do
    title = "4444444444-20270104-AB12CD34EF56-7A" <> " " <> String.duplicate("FAKTURA/", 13)
    assert String.length(title) == 140

    [_payer, _recipient, written] = texts(%{title: title})
    lines = String.split(written, "|")

    assert Enum.map(lines, &String.length/1) == [35, 35, 35, 35]
    assert Enum.join(lines) == title
  end

  test "cuts a long name to two lines of 35 characters" do
    [_payer, recipient, _title] = texts(%{recipient: String.duplicate("Nazwa ", 20)})
    assert recipient |> String.split("|") |> Enum.map(&String.length/1) == [35, 35]
  end

  # The texts of the payer, the recipient and the title in the line of one transfer.
  defp texts(attrs) do
    line = ElixirFile.encode([transfer(attrs)], @payer, @date)

    ~r/"([^"]*)"/
    |> Regex.scan(line, capture: :all_but_first)
    |> List.flatten()
    |> Enum.slice(2, 3)
  end

  defp transfer(attrs) do
    %{
      id: Ash.UUIDv7.generate(),
      recipient: "Acme Sp. z o.o.",
      account: "PL93 1020 0003 0000 7777 8888 9999",
      amount: Money.new!(:PLN, "1234.56"),
      title: "FV/1/2027"
    }
    |> Map.merge(attrs)
    |> BatchTransfer.new()
  end
end
