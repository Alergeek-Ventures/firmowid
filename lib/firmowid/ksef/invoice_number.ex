defmodule Firmowid.Ksef.InvoiceNumber do
  @moduledoc """
  Reads the number KSeF gave an invoice: the seller's NIP, the day, a technical part and a CRC-8
  checksum (polynomial 0x07, initial value 0), which catches a misread character.

  https://github.com/CIRFMF/ksef-docs/blob/main/faktury/numer-ksef.md

  KSeF 1.0, until January 2026, put one more hyphen in the technical part. KSeF still takes those
  numbers (`KsefNumber` in https://api.ksef.mf.gov.pl/docs/v2), but how their checksum was counted
  is not published.
  """

  import Bitwise

  @format ~r/\A(\d{10})-\d{8}-[0-9A-F]{12}-([0-9A-F]{2})\z/
  @old_format ~r/\A(\d{10})-(\d{8})-[0-9A-F]{6}-[0-9A-F]{6}-[0-9A-F]{2}\z/
  @old_format_until "20260131"
  @data_length 32

  @doc """
  Returns the NIP of the seller in the number, `:error` when the number is misread, or
  `{:unverified, nip}` for a number of KSeF 1.0, whose checksum cannot be checked.
  """
  @spec seller_nip(String.t()) :: {:ok, String.t()} | {:unverified, String.t()} | :error
  def seller_nip(number) do
    case {Regex.run(@format, number), Regex.run(@old_format, number)} do
      {[_number, nip, checksum], _old} ->
        if checksum(binary_part(number, 0, @data_length)) == checksum,
          do: {:ok, nip},
          else: :error

      {nil, [_number, nip, day]} when day <= @old_format_until ->
        {:unverified, nip}

      _neither ->
        :error
    end
  end

  @doc "Returns the checksum of the number's first three parts, the dashes between them included."
  @spec checksum(String.t()) :: String.t()
  def checksum(data) do
    crc =
      for <<byte <- data>>, reduce: 0 do
        crc -> Enum.reduce(1..8, bxor(crc, byte), fn _bit, crc -> shift(crc) end)
      end

    Base.encode16(<<crc>>)
  end

  defp shift(crc) when crc >= 0x80, do: bxor(crc <<< 1 &&& 0xFF, 0x07)
  defp shift(crc), do: crc <<< 1
end
