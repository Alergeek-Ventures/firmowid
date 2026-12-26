defmodule Firmowid.Finances.PaymentFileTest do
  @moduledoc "Checks the lines, amounts and encoding of the payment file against the banks' descriptions."
  use ExUnit.Case, async: true

  alias Firmowid.Finances.PaymentFile

  @payer %{account: "PL97 1050 0099 7603 1234 5678 9012", name: "Biuro Cyfrowe sp. z o.o."}
  @account "81109010140000071219800001"
  @date ~D[2026-12-28]

  defp transfer(attrs \\ %{}) do
    PaymentFile.transfer(
      Map.merge(
        %{
          amount: Money.new!(:PLN, "1845.37"),
          title: "1111111111-20260105-0A1B2C3D4E5F-01, FV/001",
          account: "PL81 1090 1014 0000 0712 1980 0001",
          recipient: "Żółta Łąka Sp. z o.o."
        },
        attrs
      )
    )
  end

  test "writes each transfer as one line of 15 fields, also two to the same company" do
    second = transfer(%{amount: Money.new!(:PLN, "0.1"), title: "FV/002"})
    file = PaymentFile.encode([transfer(), second], @payer, @date)

    assert String.ends_with?(file, "\r\n")
    assert [first_line, second_line] = String.split(file, "\r\n", trim: true)

    # CP852, byte by byte: "Ż" BD, "ó" A2, "ł" 88, "Ł" 9D, "ą" A5.
    assert first_line ==
             ~s(110,20261228,184537,10500099,0,"97105000997603123456789012","#{@account}",) <>
               ~s("Biuro Cyfrowe sp. z o.o.",) <>
               ~s(") <>
               <<0xBD, 0xA2, 0x88>> <>
               "ta " <>
               <<0x9D, 0xA5>> <>
               ~s(ka Sp. z o.o.",0,10901014,) <>
               ~s("1111111111-20260105-0A1B2C3D4E5F-01|, FV/001","","","51")

    assert second_line =~ ~s(110,20261228,10,10500099,0,)
    assert second_line =~ ~s("#{@account}")
    assert second_line =~ ~s("FV/002","","","51")
  end

  test "the sum of the lines is the total shown, to the grosz" do
    transfers =
      for amount <- ["0.01", "19.99", "1845.37", "33333.33"],
          do: transfer(%{amount: Money.new!(:PLN, amount)})

    written =
      transfers
      |> PaymentFile.encode(@payer, @date)
      |> String.split("\r\n", trim: true)
      |> Enum.map(&(&1 |> String.split(",") |> Enum.at(2) |> String.to_integer()))

    assert written == [1, 1999, 184_537, 3_333_333]
    assert Money.equal?(PaymentFile.total(transfers), Money.new!(:PLN, "35198.70"))
    assert Enum.sum(written) == 3_519_870
  end

  test "a long title and name are cut to the lines a bank takes" do
    long =
      transfer(%{
        title: String.duplicate("Ś123456789", 20),
        recipient: String.duplicate("a", 90)
      })

    assert String.length(long.title) == 140
    assert String.length(long.recipient) == 70

    fields = [long] |> PaymentFile.encode(@payer, @date) |> String.split(",")
    title_lines = fields |> Enum.at(11) |> String.trim("\"") |> :binary.split("|", [:global])

    assert Enum.map(title_lines, &byte_size/1) == [35, 35, 35, 35]
    assert Enum.at(fields, 8) == ~s("#{String.duplicate("a", 35)}|#{String.duplicate("a", 35)}")
  end

  test "text cannot break a line, and shows as the bank gets it" do
    transfer =
      transfer(%{
        recipient: "„Łąka” | Müller & Syn\r\n110",
        title: ~s(FV"1"_2026 – №5|b)
      })

    assert transfer.recipient == "Łąka Muller Syn 110"
    assert transfer.title =~ ~r"^[0-9A-Za-z()\-/,. ]+$"

    file = PaymentFile.encode([transfer], @payer, @date)
    assert length(String.split(file, "\r\n", trim: true)) == 1
    assert length(:binary.matches(file, ~s("))) == 16
  end

  test "names why a transfer cannot be in the file" do
    reason = &transfer(&1).skip_reason

    assert reason.(%{}) == nil
    assert reason.(%{account: nil}) == :no_account
    assert reason.(%{account: " "}) == :no_account
    assert reason.(%{account: "81109010140000071219800002"}) == :invalid_account
    assert reason.(%{account: "DE89370400440532013000"}) == :foreign_account
    assert reason.(%{account: "61101000712223123456789000"}) == :tax_or_zus
    assert reason.(%{account: "75600000020260123456789000"}) == :tax_or_zus
    assert reason.(%{amount: Money.new!(:EUR, "10")}) == :currency
    assert reason.(%{amount: Money.new!(:PLN, "0")}) == :no_amount
    assert reason.(%{amount: nil}) == :no_amount
    assert reason.(%{recipient: nil}) == :no_recipient
  end

  test "pays only from a Polish account in PLN" do
    assert PaymentFile.payer_account?(%{iban: @payer.account, currency: "PLN"})
    refute PaymentFile.payer_account?(%{iban: @payer.account, currency: "EUR"})
    refute PaymentFile.payer_account?(%{iban: "DE89370400440532013000", currency: "PLN"})
  end
end
