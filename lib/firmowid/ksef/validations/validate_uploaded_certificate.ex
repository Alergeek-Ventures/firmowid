defmodule Firmowid.Ksef.Validations.ValidateUploadedCertificate do
  @moduledoc """
  Refuses an uploaded KSeF certificate and private key that cannot sign, and reports why.

  Both files arrive as the raw bytes the user uploaded. Bytes that are not text (a DER file,
  or a PEM file with binary data after it) are refused here rather than failing when stored as
  JSON. A key that does not open with the password or belongs to another certificate is refused
  here too, before the session worker tries to sign in with it.

  The user only sees that the files or the password are wrong, and nothing crashes, so every
  refusal is logged and reported to Sentry with its reason. A wrong password and a key format
  we cannot read both end as `invalid_private_key`; the key's format and encryption, read
  without decrypting it, tell them apart. Sentry's privacy filter drops error messages, so the
  reason goes as a tag and the rest as extra data; nothing from the files' contents goes along.
  """
  use Ash.Resource.Validation
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Ksef.Services.XadesSigner
  alias Firmowid.Sentry

  require Logger

  defmodule KsefCertificateError do
    @moduledoc "The Sentry event of an uploaded KSeF certificate or key that was refused."
    defexception [:reason]

    @impl true
    def message(%{reason: reason}), do: "KSeF certificate refused: #{reason}"
  end

  @certificate_reasons [:certificate_not_text, :invalid_certificate]

  @impl true
  def validate(changeset, _opts, _context) do
    certificate = Ash.Changeset.get_argument(changeset, :certificate)
    private_key = Ash.Changeset.get_argument(changeset, :private_key)
    password = Ash.Changeset.get_argument(changeset, :private_key_password)

    case refusal(certificate, private_key, password) do
      :ok ->
        :ok

      {:error, reason} ->
        report(reason, certificate, private_key, password, changeset.tenant)

        {:error,
         field: if(reason in @certificate_reasons, do: :certificate, else: :private_key),
         message: gettext_noop("Could not sign in to KSeF. Check the files and the key password.")}
    end
  end

  defp refusal(certificate, private_key, password) do
    cond do
      not String.valid?(certificate) ->
        {:error, :certificate_not_text}

      not match?({:ok, _certificate}, X509.Certificate.from_pem(certificate)) ->
        {:error, :invalid_certificate}

      not String.valid?(private_key) ->
        {:error, :private_key_not_text}

      true ->
        XadesSigner.validate_credentials(certificate, private_key, password)
    end
  end

  defp report(reason, certificate, private_key, password, organization_id) do
    reason = reason_name(reason)

    details =
      Map.merge(
        %{
          passphrase_entered: password not in [nil, ""],
          certificate_file_bytes: byte_size(certificate),
          key_file_bytes: byte_size(private_key)
        },
        XadesSigner.describe_private_key(private_key)
      )

    Logger.warning(
      "KSeF certificate refused",
      [error_kind: reason, organization_id: organization_id] ++ Map.to_list(details)
    )

    Sentry.capture_exception(%KsefCertificateError{reason: reason},
      event_source: :ksef_certificate,
      tags: %{
        source: "ksef_certificate",
        action: "authenticate_with_uploaded_certificate",
        error_kind: reason,
        organization_id: organization_id
      },
      extra: details
    )
  end

  # XadesSigner's reasons are atoms; anything else is classified without its contents.
  defp reason_name(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp reason_name(reason), do: Firmowid.ErrorKind.classify(reason)
end
