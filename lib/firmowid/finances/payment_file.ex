defmodule Firmowid.Finances.PaymentFile do
  @moduledoc """
  Builds the Elixir-O file (`.pli`) with domestic PLN transfers that a company imports in its bank.

  Each transfer is one line of 15 fields, without a header, ended with CRLF and encoded in CP852:

      110,date,amount in groszy,payer's bank,0,"payer's account","recipient's account",
      "payer","recipient",0,recipient's bank,"title","","","51"

  Banks publish their own descriptions of the format. This file keeps to what these have in common:

    * mBank: https://www.mbank.pl/firmy/uslugi-serwis-transakcyjny/import-przelewow and, for
      CompanyNet, https://www.mbank.pl/pdf/msp-korporacje/mbank-companynet/mbank-companynet-struktura-zbioru-importu-eksportu-danych-w-formacie-elixir-v1.82.pdf
    * PKO BP: https://pkobp.pl/api/public/6e6a1851-ebd2-418e-b8d2-5edfc0856a85.pdf
    * Bank Millennium: https://www.bankmillennium.pl/documents/10184/112009/Elixir-0_PL_2012-09-18_Opis_formatu_pliku_platnosci_krajowych_do_importu_w_systemie_Millenet_1363445.pdf/1c8a069d-91b3-4107-a892-1e1a952650ef
    * Alior Bank: http://www.aliorbank.pl/dam/jcr:a6793007-a778-4e5a-87d4-6ca46d567f71/opis-formatu-pliku-platnosci-krajowych-pli-split-payment-businesspro-aliorbusiness.pdf
    * BNP Paribas: https://www.bnpparibas.pl/_fileserver/item/1543048

  Not among them: Nest Bank wants 17 fields
  (https://nestbank.pl/assets/gen/import-przelewow_nestbank.pdf), Erste Bank (formerly Santander)
  states CP1250 in its iBiznes24 guide, ING does not say whether it reads CP852
  (https://www.ing.pl/_fileserver/item/1122382) and Bank Pekao publishes no description.
  """

  alias Firmowid.Core.Validations.ValidateIban
  alias Firmowid.Finances.AccountNumber

  # PKO recommends CP852 and discourages CP1250, Alior Business reads CP852 only, and the others
  # let the user choose it on import.
  @polish_letters %{
    "ą" => 0xA5,
    "ć" => 0x86,
    "ę" => 0xA9,
    "ł" => 0x88,
    "ń" => 0xE4,
    "ó" => 0xA2,
    "ś" => 0x98,
    "ź" => 0xAB,
    "ż" => 0xBE,
    "Ą" => 0xA4,
    "Ć" => 0x8F,
    "Ę" => 0xA8,
    "Ł" => 0x9D,
    "Ń" => 0xE3,
    "Ó" => 0xE0,
    "Ś" => 0x97,
    "Ź" => 0x8D,
    "Ż" => 0xBD
  }

  # A text field is up to four lines of 35 characters.
  @line 35
  @max_name 2 * @line
  @max_title 4 * @line

  # Sort codes of the tax office's individual accounts and of ZUS: both take another kind of
  # transfer (type 71, with the period and the form in its title).
  @tax_office_bank "10100071"
  @zus_bank "60000002"

  @typedoc "Why a transfer cannot be in the file."
  @type skip_reason ::
          :currency
          | :no_amount
          | :no_recipient
          | :no_account
          | :foreign_account
          | :invalid_account
          | :tax_or_zus

  @typedoc "What a transfer states, before it is fitted to the file."
  @type details :: %{
          required(:amount) => Money.t() | nil,
          required(:title) => String.t(),
          required(:account) => String.t() | nil,
          required(:recipient) => String.t() | nil,
          optional(any()) => any()
        }

  @typedoc """
  A transfer as the file states it, so that what is shown before the download is what the bank
  gets. One with a `skip_reason` is not written: its amount and account may be missing.
  """
  @type transfer :: %{
          amount: Money.t() | nil,
          title: String.t(),
          account: String.t() | nil,
          recipient: String.t(),
          skip_reason: skip_reason() | nil
        }

  @doc """
  Fits the details to the file: rounds the amount to groszy, writes the account as a bare NRB, and
  keeps in the texts only Polish letters, digits and `( ) - / , .`, which every bank above takes.
  """
  @spec transfer(details()) :: transfer()
  def transfer(details) do
    transfer = %{
      amount: details.amount && Money.round(details.amount),
      title: text(details.title, @max_title),
      account: AccountNumber.key(details.account),
      recipient: text(details.recipient, @max_name),
      skip_reason: nil
    }

    %{transfer | skip_reason: skip_reason(transfer)}
  end

  @doc "Whether a transfer can be paid from this account: only a Polish one in PLN can."
  @spec payer_account?(%{:iban => String.t(), :currency => String.t(), optional(any()) => any()}) ::
          boolean()
  def payer_account?(%{iban: iban, currency: "PLN"}), do: iban |> AccountNumber.key() |> nrb?()
  def payer_account?(_account), do: false

  @doc "The sum of the transfers."
  @spec total([transfer()]) :: Money.t()
  def total(transfers), do: Enum.reduce(transfers, Money.new!(:PLN, 0), &Money.add!(&2, &1.amount))

  @doc """
  Writes the transfers to the file's content. Raises for a transfer with a `skip_reason`.

  The date is the day of execution; mBank rejects a file with a past one.
  """
  @spec encode([transfer()], %{account: String.t(), name: String.t()}, Date.t()) :: binary()
  def encode(transfers, payer, %Date{} = date) do
    payer_account = AccountNumber.key(payer.account)
    payer_name = text(payer.name, @max_name)

    transfers
    |> Enum.map_join(fn %{skip_reason: nil} = transfer ->
      Enum.join(
        [
          "110",
          Calendar.strftime(date, "%Y%m%d"),
          groszy(transfer.amount),
          bank(payer_account),
          "0",
          quoted(payer_account),
          quoted(transfer.account),
          quoted(lines(payer_name)),
          quoted(lines(transfer.recipient)),
          "0",
          bank(transfer.account),
          quoted(lines(transfer.title)),
          quoted(""),
          quoted(""),
          quoted("51")
        ],
        ","
      ) <> "\r\n"
    end)
    |> to_cp852()
  end

  defp skip_reason(transfer) do
    cond do
      is_nil(transfer.amount) or not Money.positive?(transfer.amount) -> :no_amount
      Money.to_currency_code(transfer.amount) != :PLN -> :currency
      transfer.recipient == "" -> :no_recipient
      true -> account_skip_reason(transfer.account)
    end
  end

  defp account_skip_reason(nil), do: :no_account

  defp account_skip_reason(account) do
    cond do
      account =~ ~r/^(?!PL)[A-Z]{2}\d{2}/ -> :foreign_account
      not nrb?(account) -> :invalid_account
      bank(account) in [@tax_office_bank, @zus_bank] -> :tax_or_zus
      true -> nil
    end
  end

  defp nrb?(account), do: is_binary(account) and account =~ ~r/^\d{26}$/ and ValidateIban.valid?("PL" <> account)

  defp bank(account), do: String.slice(account, 2, 8)

  defp groszy(amount), do: amount |> Money.to_decimal() |> Decimal.mult(100) |> Decimal.to_integer()

  # mBank wants the separator after exactly every 35 characters, so words are cut too. A KSeF
  # number has 35, and stays whole in the first line of the title.
  defp lines(text), do: text |> String.graphemes() |> Enum.chunk_every(@line) |> Enum.map_join("|", &Enum.join/1)

  defp quoted(text), do: ~s("#{text}")

  # Every quotation mark and "|" would break the record, and Alior rejects other characters too.
  defp text(nil, _max), do: ""

  defp text(value, max) do
    value
    |> String.normalize(:nfc)
    |> String.graphemes()
    |> Enum.map_join(&if(is_map_key(@polish_letters, &1), do: &1, else: ascii(&1)))
    |> String.replace(~r/ +/, " ")
    |> String.trim()
    |> String.slice(0, max)
    |> String.trim()
  end

  defp ascii(grapheme) do
    grapheme
    |> AnyAscii.transliterate()
    |> IO.iodata_to_binary()
    |> String.replace(~r"[^0-9A-Za-z()\-/,.]", " ")
  end

  defp to_cp852(text) do
    for grapheme <- String.graphemes(text), into: <<>> do
      case @polish_letters do
        %{^grapheme => byte} -> <<byte>>
        _ascii -> grapheme
      end
    end
  end
end
