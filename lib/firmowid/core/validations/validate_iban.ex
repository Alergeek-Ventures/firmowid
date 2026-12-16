defmodule Firmowid.Core.Validations.ValidateIban do
  @moduledoc """
  Ash validation for bank account numbers (IBANs).

  Validates the IBAN layout, the total length bounds, and the ISO 7064 mod-97
  checksum. Per-country BBAN lengths from the IBAN registry are intentionally
  not enforced — the mod-97 check already rejects mistyped numbers.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  @min_length 15
  @max_length 34

  @impl true
  def validate(changeset, opts, _context) do
    field = opts[:field] || :bank_account_number

    case Ash.Changeset.get_attribute(changeset, field) do
      value when is_binary(value) and value != "" ->
        if valid?(value) do
          :ok
        else
          {:error, field: field, message: gettext_noop("must be a valid bank account number (IBAN)")}
        end

      _ ->
        :ok
    end
  end

  @impl true
  def atomic(changeset, opts, context) do
    validate(changeset, opts, context)
  end

  @doc """
  Adds the `PL` prefix to a Polish account number typed as 26 digits.

  The prefix is added only when `PL` plus the digits passes the checksum, so the
  result is the IBAN the person meant. Any other value is returned unchanged for
  the validation to judge.
  """
  @spec with_polish_prefix(String.t()) :: String.t()
  def with_polish_prefix(value) do
    with stripped when is_binary(stripped) <- normalize(value),
         true <- Regex.match?(~r/\A\d{26}\z/, stripped),
         true <- valid?("PL" <> stripped) do
      "PL" <> value
    else
      _ -> value
    end
  end

  @doc """
  Returns true when `value` is an IBAN with a correct layout, length and mod-97 checksum.
  Whitespace is ignored and letters may be lowercase.
  """
  @spec valid?(String.t()) :: boolean()
  def valid?(value) do
    with iban when is_binary(iban) <- normalize(value),
         true <- Regex.match?(~r/\A[A-Z]{2}\d{2}[A-Z0-9]{1,30}\z/, iban),
         true <- byte_size(iban) in @min_length..@max_length do
      mod_97(iban) == 1
    else
      _ -> false
    end
  end

  defp normalize(value) do
    case String.replace(value, ~r/\p{White_Space}/u, "") do
      "" -> nil
      stripped -> String.upcase(stripped)
    end
  end

  # ISO 7064 mod-97-10: move the first four characters to the end, replace each
  # letter with its two-digit position (A = 10 ... Z = 35), then reduce mod 97.
  defp mod_97(<<head::binary-size(4), tail::binary>>) do
    <<tail::binary, head::binary>>
    |> to_charlist()
    |> Enum.reduce(0, fn char, acc ->
      if char in ?A..?Z do
        rem(acc * 100 + (char - ?A + 10), 97)
      else
        rem(acc * 10 + (char - ?0), 97)
      end
    end)
  end
end
