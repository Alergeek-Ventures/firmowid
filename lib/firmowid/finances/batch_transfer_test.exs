defmodule Firmowid.Finances.BatchTransferTest do
  use ExUnit.Case, async: true

  alias Firmowid.Finances.BatchTransfer

  test "says why a transfer cannot be in the file" do
    reasons =
      for attrs <- [
            %{account: nil},
            %{account: "PL93102000030000777788889998"},
            %{account: "DE89370400440532013000"},
            %{account: "PL34101000712221234567890000"},
            %{amount: Money.new!(:EUR, "10")},
            %{amount: Money.new!(:PLN, 0)},
            %{amount: Money.new!(:PLN, Decimal.new("1.005"))},
            %{recipient: nil},
            %{recipient: "„&”"},
            %{account: nil, skip_reason: :split_payment}
          ],
          do: transfer(attrs).skip_reason

    assert reasons == [
             :no_account,
             :invalid_account,
             :foreign_account,
             :tax_account,
             :foreign_currency,
             :invalid_amount,
             :invalid_amount,
             :no_recipient,
             :no_recipient,
             :split_payment
           ]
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
