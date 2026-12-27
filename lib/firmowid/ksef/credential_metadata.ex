defmodule Firmowid.Ksef.CredentialMetadata do
  @moduledoc """
  Derives non-sensitive metadata from stored KSeF credentials.
  """

  # How long a token is valid: § 13 ust. 3 of the KSeF regulation (Dz.U. 2025 poz. 1815),
  # added by Dz.U. 2026 poz. 1771, https://dziennikustaw.gov.pl/DU/2026/1771
  # From 2027 a token may also be made for a chosen period of up to 365 days, which it does not
  # carry: `Firmowid.Ksef.Workers.SessionWorker` asks KSeF for the day once it has signed in.
  @tokens_made_before_2027_valid_until ~D[2027-11-30]
  @later_tokens_valid_days 90

  @doc """
  Returns the normalized hexadecimal serial number for a certificate credential.
  """
  @spec certificate_serial_number(map()) :: String.t()
  def certificate_serial_number(%{auth_type: auth_type, credentials: credentials})
      when auth_type in [:certificate, :generated_certificate] do
    credentials
    |> Jason.decode!()
    |> Map.fetch!("certificate")
    |> serial_number()
  end

  @doc """
  Returns the serial number of a PEM certificate in the form KSeF uses: upper-case
  hexadecimal padded to 16 digits, which keeps a leading zero the integer drops.
  """
  @spec serial_number(String.t()) :: String.t()
  def serial_number(certificate_pem) do
    certificate_pem
    |> X509.Certificate.from_pem!()
    |> X509.Certificate.serial()
    |> Integer.to_string(16)
    |> String.upcase()
    |> String.pad_leading(16, "0")
  end

  @doc """
  Returns the last day a KSeF credential is valid, or nil when the credential does not tell it.

  A token starts with its KSeF reference number, and that with the day the token was made:
  `20260405-EC-…|nip-…|…`.
  """
  @spec expires_on(map()) :: Date.t() | nil
  def expires_on(%{auth_type: :token, credentials: <<made_on::binary-size(8), "-", _rest::binary>>}) do
    case Calendar.ISO.parse_date(made_on, :basic) do
      {:ok, {year, _month, _day}} when year < 2027 -> @tokens_made_before_2027_valid_until
      {:ok, date} -> date |> Date.from_erl!() |> Date.add(@later_tokens_valid_days)
      {:error, _reason} -> nil
    end
  end

  def expires_on(%{auth_type: :token}), do: nil

  def expires_on(%{auth_type: auth_type, credentials: credentials})
      when auth_type in [:certificate, :generated_certificate] and is_binary(credentials) do
    case Jason.decode(credentials) do
      {:ok, %{"certificate" => certificate}} -> valid_until(certificate)
      _ -> nil
    end
  end

  def expires_on(%{credentials: nil}), do: nil

  @doc "Returns the last day a PEM certificate is valid."
  @spec valid_until(String.t()) :: Date.t()
  def valid_until(certificate_pem) do
    {:Validity, _not_before, not_after} =
      certificate_pem |> X509.Certificate.from_pem!() |> X509.Certificate.validity()

    not_after
    |> X509.DateTime.to_datetime()
    |> DateTime.to_date()
  end
end
