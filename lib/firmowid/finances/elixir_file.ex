defmodule Firmowid.Finances.ElixirFile do
  @moduledoc """
  Writes domestic transfers as an Elixir-O file (`.pli`), the text format banks import.

  One line is one transfer (order type 110, document type 51):

      110,date,amount in grosze,payer's bank,0,"payer's account","recipient's account",
      "payer","recipient",0,recipient's bank,"title","","","51"

  Banks differ in details, so the file keeps to what the instructions of all those in
  `documented_system/1` accept: lines ending with CRLF, sort codes taken from the accounts, texts
  of up to four lines of 35 characters separated by `|` (the payer's of three), and only the
  characters every one of them allows. They want Polish letters in different encodings, so the file
  has none: "ł" is written as "l". It has no address of the recipient either: it is optional, some
  banks take it for a part of the name, and it would tell the bank where the employees live.

  Instructions: [mBank](https://www.mbank.pl/pdf/koszyk_przelewow_-_instrukcja_importu_przelewow.pdf),
  [PKO BP](https://www.pkobp.pl/api/public/6e6a1851-ebd2-418e-b8d2-5edfc0856a85.pdf),
  [Nest Bank](https://nestbank.pl/assets/gen/import-przelewow_nestbank.pdf),
  [Alior Bank](https://www.aliorbank.pl/dam/jcr:a6793007-a778-4e5a-87d4-6ca46d567f71/opis-formatu-pliku-platnosci-krajowych-pli-split-payment-businesspro-aliorbusiness.pdf),
  Bank Millennium (linked from Millenet's help).
  """

  alias Firmowid.Finances.AccountNumber
  alias Firmowid.Finances.BatchTransfer

  @line_length 35

  @mbank "1140"
  @nest "1870"

  # mBank's limits of one file.
  @mbank_transfers 50
  @mbank_bytes 10_240

  # The online banking whose own instructions describe the format, by the bank code of an account
  # (the four digits after its check digits).
  @documented_systems %{
    "1020" => "iPKO biznes",
    @mbank => "mBank",
    "1160" => "Millenet",
    @nest => "Nest Bank",
    "2490" => "Alior Business"
  }

  @type payer :: %{name: String.t(), address: String.t() | nil, account: String.t()}

  @doc "Encodes the transfers, none of which may have a `skip_reason`, to be made on `date`."
  @spec encode([BatchTransfer.t()], payer(), Date.t()) :: binary()
  def encode(transfers, payer, date), do: Enum.map_join(transfers, &(line(&1, payer, date) <> "\r\n"))

  @doc "The online banking of the account's bank, when its instructions describe the format."
  @spec documented_system(String.t()) :: String.t() | nil
  def documented_system(account), do: @documented_systems[bank_code(account)]

  @doc """
  The limit of the paying account's bank that the file exceeds, or `nil`. mBank takes up to 50
  transfers and 10,240 bytes; the number of transfers is reported when both are exceeded.
  """
  @spec exceeded_limit(binary(), String.t()) :: {:transfers, pos_integer()} | :size | nil
  def exceeded_limit(file, account) do
    cond do
      bank_code(account) != @mbank ->
        nil

      length(String.split(file, "\r\n", trim: true)) > @mbank_transfers ->
        {:transfers, @mbank_transfers}

      byte_size(file) > @mbank_bytes ->
        :size

      true ->
        nil
    end
  end

  defp line(%BatchTransfer{skip_reason: nil} = transfer, payer, date) do
    payer_account = AccountNumber.key(payer.account)

    Enum.join(
      [
        "110",
        Calendar.strftime(date, "%Y%m%d"),
        grosze(transfer.amount),
        sort_code(payer_account),
        "0",
        quoted([payer_account]),
        quoted([transfer.account]),
        quoted(payer_lines(payer)),
        quoted(lines(transfer.recipient, 2)),
        "0",
        sort_code(transfer.account),
        quoted(lines(transfer.title, 4)),
        quoted([]),
        quoted([]),
        quoted(["51"])
        # Nest Bank describes two more fields, which it does not read.
        | if(bank_code(payer_account) == @nest, do: [quoted([]), quoted([])], else: [])
      ],
      ","
    )
  end

  # The file must pay what the screen shows, so a fraction of a grosz is refused, not rounded.
  defp grosze(%Money{currency: :PLN} = amount) do
    grosze = amount |> Money.to_decimal() |> Decimal.mult(100)
    true = Decimal.integer?(grosze) and Decimal.positive?(grosze)
    grosze |> Decimal.to_integer() |> Integer.to_string()
  end

  defp sort_code(account), do: String.slice(account, 2, 8)

  defp bank_code(account), do: account |> AccountNumber.key() |> String.slice(2, 4)

  defp quoted(lines), do: ~s("#{Enum.join(lines, "|")}")

  # The first two lines are for the name, also when it needs one; the third has the street, without
  # the postal code and the town.
  defp payer_lines(payer) do
    name = lines(payer.name, 2)
    [street | _town] = String.split(payer.address || "", ~r/[,\s]+(?=\d{2}-\d{3}\b)/u, parts: 2)

    name ++ List.duplicate("", 2 - length(name)) ++ lines(street, 1)
  end

  # Cut every 35 characters and not at a space, because some banks join the lines back.
  defp lines(text, count) do
    text
    |> BatchTransfer.text()
    |> String.to_charlist()
    |> Enum.chunk_every(@line_length)
    |> Enum.take(count)
    |> Enum.map(&List.to_string/1)
  end
end
