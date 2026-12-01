defmodule Firmowid.Ksef.CredentialMetadata do
  @moduledoc """
  Derives non-sensitive metadata from stored KSeF certificate credentials.
  """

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
  Returns the expiration date for a KSeF credential.
  """
  @spec expires_on(map()) :: Date.t() | nil
  def expires_on(%{auth_type: :token}), do: ~D[2027-01-01]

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
