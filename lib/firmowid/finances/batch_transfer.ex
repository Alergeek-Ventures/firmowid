defmodule Firmowid.Finances.BatchTransfer do
  @moduledoc """
  One domestic transfer of a batch a company could import into its bank, or the reason it cannot be a
  part of one. No file is written yet, only the list of what to pay reads it; the file and a batch of
  payouts, which the payout reasons are for, are work in progress (FIR-432).
  """

  alias Firmowid.Core.Validations.ValidateIban
  alias Firmowid.Finances.AccountNumber

  # The tax office's individual accounts and those of ZUS, by sort code.
  @tax_sort_codes ["10100071", "60000002"]

  @enforce_keys [:id, :recipient, :account, :amount, :title]
  defstruct [:id, :recipient, :account, :amount, :title, :skip_reason]

  @typedoc """
  Why a transfer stays out of the file. The source gives its own reasons (a payout still to be
  calculated, an invoice for split payment); the rest follow from the transfer itself.
  """
  @type skip_reason ::
          :split_payment
          | :already_paid
          | :payout_incomplete
          | :payout_unsupported
          | :no_recipient
          | :foreign_currency
          | :invalid_amount
          | :tax_account
          | :no_account
          | :foreign_account
          | :invalid_account

  @type t :: %__MODULE__{
          id: Ash.UUID.t(),
          recipient: String.t() | nil,
          account: String.t() | nil,
          amount: Money.t() | nil,
          title: String.t(),
          skip_reason: skip_reason() | nil
        }

  @doc """
  Builds a transfer, with the account as the 26 digits of its NRB when it is a Polish one. A
  `:skip_reason` the source gives comes before those found here.
  """
  @spec new(map()) :: t()
  def new(attrs) do
    transfer = struct!(__MODULE__, Map.update!(attrs, :account, &AccountNumber.key/1))
    %{transfer | skip_reason: transfer.skip_reason || skip_reason(transfer)}
  end

  defp skip_reason(transfer) do
    cond do
      text(transfer.recipient) == "" -> :no_recipient
      transfer.amount.currency != :PLN -> :foreign_currency
      not whole_grosze?(transfer.amount) -> :invalid_amount
      is_nil(transfer.account) -> :no_account
      polish_account?(transfer.account) -> if tax_account?(transfer.account), do: :tax_account
      String.match?(transfer.account, ~r/^(?!PL)[A-Z]{2}/) -> :foreign_account
      true -> :invalid_account
    end
  end

  # Nothing to pay, or a fraction of a grosz that a rounding would hide.
  defp whole_grosze?(amount) do
    grosze = amount |> Money.to_decimal() |> Decimal.mult(100)
    Decimal.positive?(grosze) and Decimal.integer?(grosze)
  end

  defp tax_account?(account), do: String.slice(account, 2, 8) in @tax_sort_codes

  @doc "Whether `account` is a Polish account number with a correct checksum, in any spelling."
  @spec polish_account?(String.t() | nil) :: boolean()
  def polish_account?(account) do
    case AccountNumber.key(account) do
      <<nrb::binary-size(26)>> ->
        String.match?(nrb, ~r/^\d{26}$/) and ValidateIban.valid?("PL" <> nrb)

      _other ->
        false
    end
  end

  @doc """
  The text as the file has it, empty when no character of it is allowed. Quotes, commas and pipes
  delimit the format, and Alior Bank takes only the characters left here.
  """
  @spec text(String.t() | nil) :: String.t()
  def text(text) do
    (text || "")
    |> AnyAscii.transliterate()
    |> IO.iodata_to_binary()
    |> String.replace("_", "-")
    |> String.replace(~r/[^A-Za-z0-9()\-\/.]+/, " ")
    |> String.trim()
  end

  @doc "The sum of the transfers, zero for none."
  @spec total([t()]) :: Money.t()
  def total(transfers), do: Enum.reduce(transfers, Money.new!(:PLN, 0), &Money.add!(&2, &1.amount))
end
