defmodule Firmowid.Blobs.PdfSignature do
  @moduledoc """
  Reads the electronic signatures embedded in a PDF (PAdES) and checks them.

  Only a podpis zaufany can fail the check. podpis.gov.pl seals it with the certificate of
  the minister for informatisation, issued by the EuroCert qualified CA from the Polish
  trusted list. For such a signature the gap between its byte ranges must hold exactly
  the signature, the digest and the RSA signature must match, and anything added after it
  must be covered by a later signature whose digest matches. Any other signature (qualified, personal
  ID card, a timestamp) is only described: its formats vary too much to reject a file
  because one of them could not be checked.

  Revocation lists are not checked.
  """

  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Blobs.BoundedCommand

  @typedoc """
  `:trusted_profile` is a valid podpis zaufany. `:unverified` is another signature
  whose digest matches and that reaches the end of the file, but whose signer and
  certificate were not checked. `:unchecked` is a signature this module cannot check.
  """
  @type signature :: %{
          kind: :trusted_profile | :unverified | :unchecked,
          signer_name: String.t() | nil,
          signed_at: DateTime.t() | nil
        }

  @type error :: :invalid_signature | :modified_after_signing | :unreadable

  # The CA that issues the seal certificate podpis.gov.pl signs with. Downloaded from the
  # seal certificate's Authority Information Access URI and matched against the Polish
  # trusted list (https://nccert.pl/tsl/PL_TSL.xml); valid until February 2028.
  @trust_anchor_path Application.app_dir(:firmowid, "priv/certificates/eurocert_qca03.der")
  @external_resource @trust_anchor_path
  @trust_anchor File.read!(@trust_anchor_path)

  # organizationIdentifier of Ministerstwo Cyfryzacji in the seal certificate's subject.
  @seal_organization_identifier "VATPL-5252955037"

  @signed_data {1, 2, 840, 113_549, 1, 7, 2}
  @message_digest {1, 2, 840, 113_549, 1, 9, 4}
  @sha256 {2, 16, 840, 1, 101, 3, 4, 2, 1}
  @organization_identifier {2, 5, 4, 97}
  @common_name {2, 5, 4, 3}

  @digests %{
    {1, 3, 14, 3, 2, 26} => :sha,
    @sha256 => :sha256,
    {2, 16, 840, 1, 101, 3, 4, 2, 2} => :sha384,
    {2, 16, 840, 1, 101, 3, 4, 2, 3} => :sha512
  }

  # DigestInfo headers for SHA-256, with and without the NULL algorithm parameters.
  # podpis.gov.pl omits them, which OpenSSL and :public_key.verify/4 reject.
  @sha256_digest_info_headers [
    Base.decode16!("3031300D060960864801650304020105000420"),
    Base.decode16!("302F300B06096086480165030402010420")
  ]

  @doc """
  Returns the signatures in the PDF at `path`, oldest first; an empty list means an
  unsigned PDF.
  """
  @spec verify(String.t()) :: {:ok, [signature()]} | {:error, error()}
  # sobelow_skip ["Traversal.FileModule"]
  # path is a temporary upload allocated by Phoenix LiveView, never a web parameter.
  def verify(path) do
    with {:ok, dictionaries} <- signature_dictionaries(path) do
      pdf = File.read!(path)

      dictionaries
      |> Enum.sort_by(&end_offset(&1["/ByteRange"]))
      |> Enum.reduce_while({:ok, []}, fn dictionary, {:ok, checked} ->
        case check(dictionary, pdf) do
          {:ok, signature} -> {:cont, {:ok, [{dictionary, signature} | checked]}}
          error -> {:halt, error}
        end
      end)
      |> nothing_after_trusted_profile(pdf)
    end
  end

  @doc "Tells whether the file at `path` starts like a PDF, whatever its name."
  @spec pdf?(String.t()) :: boolean()
  # sobelow_skip ["Traversal.FileModule"]
  # path is a temporary upload allocated by Phoenix LiveView, never a web parameter.
  def pdf?(path) do
    File.open!(path, [:read, :binary], &IO.binread(&1, 5)) == "%PDF-"
  end

  @doc "Untranslated message explaining a verification error to the person who uploaded the file."
  @spec error_message(:invalid_signature | :modified_after_signing) :: String.t()
  def error_message(:invalid_signature),
    do:
      gettext_noop(
        "The Trusted Profile signature in this file is invalid. Sign the downloaded document again and upload the new file."
      )

  def error_message(:modified_after_signing),
    do:
      gettext_noop(
        "This file was changed after it was signed with a Trusted Profile. Upload the file exactly as you saved it after signing."
      )

  defp signature_dictionaries(path) do
    with {:ok, output, 0} <-
           BoundedCommand.run(
             "qpdf",
             ["--no-warn", "--warning-exit-0", "--json", "--json-key=qpdf", path],
             60_000,
             32_000_000
           ),
         {:ok, %{"qpdf" => [_header, objects]}} <- Jason.decode(output) do
      {:ok,
       for(
         {_reference, %{"value" => %{"/ByteRange" => _} = dictionary}} <- objects,
         do: dictionary
       )}
    else
      _error -> {:error, :unreadable}
    end
  end

  defp end_offset([_start, _length, offset, length]) when is_integer(offset) and is_integer(length), do: offset + length

  defp end_offset(_byte_range), do: 0

  # Content added after a podpis zaufany is accepted only when a later signature whose
  # digest matches covers it to the end of the file; a dictionary that merely declares a
  # later range does not.
  defp nothing_after_trusted_profile({:ok, newest_first}, pdf) do
    {later, rest} =
      Enum.split_while(newest_first, fn {_dictionary, signature} ->
        signature.kind != :trusted_profile
      end)

    covered? =
      case rest do
        [] ->
          true

        [{dictionary, _signature} | _older] ->
          covers_end_of_file?(dictionary, pdf) or
            Enum.any?(later, fn {_dictionary, signature} -> signature.kind == :unverified end)
      end

    if covered?,
      do: {:ok, newest_first |> Enum.reverse() |> Enum.map(fn {_dictionary, signature} -> signature end)},
      else: {:error, :modified_after_signing}
  end

  defp nothing_after_trusted_profile(error, _pdf), do: error

  defp check(dictionary, pdf) do
    description = %{
      signer_name: text(dictionary["/Name"]),
      signed_at: signing_time(dictionary["/M"])
    }

    case signer(dictionary) do
      {:ok, signer_info, certificate} ->
        if trusted_profile_seal?(certificate) do
          check_trusted_profile(dictionary, signer_info, certificate, pdf, description)
        else
          {:ok, describe_other(dictionary, signer_info, certificate, pdf, description)}
        end

      :error ->
        {:ok, Map.put(description, :kind, :unchecked)}
    end
  end

  defp check_trusted_profile(dictionary, signer_info, certificate, pdf, description) do
    with {:ok, signed_bytes} <- signed_bytes(dictionary, pdf),
         true <- message_digest_matches?(signer_info, signed_bytes),
         true <- rsa_signature_valid?(signer_info, certificate),
         true <- valid_at?(certificate, description.signed_at),
         true <- valid_at?(trust_anchor(), description.signed_at) do
      {:ok, Map.put(description, :kind, :trusted_profile)}
    else
      _invalid -> {:error, :invalid_signature}
    end
  end

  defp describe_other(dictionary, signer_info, certificate, pdf, description) do
    description =
      Map.update!(
        description,
        :signer_name,
        &(&1 || subject_attribute(certificate, @common_name))
      )

    with {:ok, signed_bytes} <- signed_bytes(dictionary, pdf),
         true <- message_digest_matches?(signer_info, signed_bytes),
         true <- covers_end_of_file?(dictionary, pdf) do
      Map.put(description, :kind, :unverified)
    else
      _not_checked -> Map.put(description, :kind, :unchecked)
    end
  end

  # A trailing newline after the final %%EOF does not change what a reader displays.
  defp covers_end_of_file?(%{"/ByteRange" => byte_range}, pdf) do
    signed_end = end_offset(byte_range)
    String.trim(binary_part(pdf, signed_end, byte_size(pdf) - signed_end)) == ""
  end

  # The gap between both ranges must hold exactly this signature's hex string, so no
  # unsigned content can hide there.
  defp signed_bytes(%{"/ByteRange" => [0, length, offset, tail_length], "/Contents" => "b:" <> contents}, pdf)
       when is_integer(length) and is_integer(offset) and is_integer(tail_length) and length >= 0 and
              offset == length + byte_size(contents) + 2 and tail_length >= 0 and offset + tail_length <= byte_size(pdf) do
    if String.downcase(binary_part(pdf, length, offset - length)) ==
         "<" <> String.downcase(contents) <> ">",
       do: {:ok, binary_part(pdf, 0, length) <> binary_part(pdf, offset, tail_length)},
       else: :error
  end

  defp signed_bytes(_dictionary, _pdf), do: :error

  # /Contents is zero-padded; the BER decoder ignores the bytes after the CMS structure.
  defp signer(%{"/Contents" => "b:" <> contents}) do
    with {:ok, cms} <- Base.decode16(contents, case: :mixed),
         {:ContentInfo, @signed_data, {:SignedData, _, _, _, certificates, _, [signer_info]}}
         when is_list(certificates) <- decode_content_info(cms),
         {:SignerInfo, _, {:issuerAndSerialNumber, {:IssuerAndSerialNumber, _, serial}}, _, _, _, _, _} <-
           signer_info,
         {:Certificate, _, _, _} = certificate <-
           Enum.find_value(certificates, &certificate_with_serial(&1, serial)) do
      {:ok, signer_info, certificate}
    else
      _error -> :error
    end
  end

  defp signer(_dictionary), do: :error

  defp certificate_with_serial({:certificate, {:Certificate, tbs, _, _} = certificate}, serial)
       when elem(tbs, 2) == serial, do: certificate

  defp certificate_with_serial(_certificate, _serial), do: nil

  # The ASN.1 decoders raise or exit on malformed input from the uploaded file.
  defp decode_content_info(cms) do
    :public_key.der_decode(:ContentInfo, cms)
  rescue
    MatchError -> :error
  catch
    :exit, _reason -> :error
  end

  defp message_digest_matches?({:SignerInfo, _, _, {_, digest_oid, _}, attributes, _, _, _}, signed_bytes)
       when is_list(attributes) and is_map_key(@digests, digest_oid) do
    digest = :crypto.hash(@digests[digest_oid], signed_bytes)
    Enum.any?(attributes, &(&1 == {:Attribute, @message_digest, [digest]}))
  end

  defp message_digest_matches?(_signer_info, _signed_bytes), do: false

  # Certificates come from an uploaded file; one that does not decode is simply not the seal.
  # The seal is recognised whatever today's date: its certificate lasts three years, and a
  # document signed while it was valid stays signed. check_trusted_profile/5 then requires
  # the signing time to fall within both certificates' validity.
  defp trusted_profile_seal?(certificate) do
    der = :public_key.der_encode(:Certificate, certificate)

    match?(
      {:ok, _},
      :public_key.pkix_path_validation(@trust_anchor, [der], verify_fun: {&ignore_expiry/3, nil})
    ) and
      subject_attribute(certificate, @organization_identifier) == @seal_organization_identifier
  rescue
    _error in [MatchError, ErlangError] -> false
  catch
    :exit, _reason -> false
  end

  defp trust_anchor, do: :public_key.der_decode(:Certificate, @trust_anchor)

  defp ignore_expiry(_certificate, {:bad_cert, :cert_expired}, state), do: {:valid, state}
  defp ignore_expiry(_certificate, {:bad_cert, reason}, _state), do: {:fail, reason}
  defp ignore_expiry(_certificate, {:extension, _extension}, state), do: {:unknown, state}
  defp ignore_expiry(_certificate, _valid, state), do: {:valid, state}

  # The signing time comes from /M, which lies inside the byte ranges the seal signs.
  defp valid_at?({:Certificate, tbs, _, _}, %DateTime{} = signed_at) do
    {:Validity, not_before, not_after} = elem(tbs, 5)

    DateTime.compare(asn1_time(not_before), signed_at) != :gt and
      DateTime.compare(signed_at, asn1_time(not_after)) != :gt
  end

  defp valid_at?(_certificate, nil), do: false

  # X.509 UTCTime has a two-digit year: 50-99 are 19xx, 00-49 are 20xx.
  defp asn1_time({:utcTime, [y1, y2 | rest]}) when [y1, y2] >= ~c"50",
    do: asn1_time({:generalTime, ~c"19" ++ [y1, y2 | rest]})

  defp asn1_time({:utcTime, time}), do: asn1_time({:generalTime, ~c"20" ++ time})

  defp asn1_time({:generalTime, time}) do
    <<year::binary-4, month::binary-2, day::binary-2, hour::binary-2, minute::binary-2, second::binary-2, "Z">> =
      to_string(time)

    {:ok, moment, 0} =
      DateTime.from_iso8601("#{year}-#{month}-#{day}T#{hour}:#{minute}:#{second}Z")

    moment
  end

  defp rsa_signature_valid?({:SignerInfo, _, _, {_, @sha256, _}, attributes, _, signature, _}, certificate) do
    digest = :crypto.hash(:sha256, :public_key.der_encode(:SignedAttributes, attributes))
    digest_info = :public_key.decrypt_public(signature, rsa_public_key(certificate))

    Enum.any?(@sha256_digest_info_headers, &(digest_info == &1 <> digest))
  rescue
    _error in [MatchError, ErlangError] -> false
  catch
    :exit, _reason -> false
  end

  defp rsa_signature_valid?(_signer_info, _certificate), do: false

  defp rsa_public_key(certificate) do
    {:OTPCertificate, tbs, _, _} =
      :Certificate
      |> :public_key.der_encode(certificate)
      |> :public_key.pkix_decode_cert(:otp)

    {:OTPSubjectPublicKeyInfo, _algorithm, {:RSAPublicKey, _, _} = key} = elem(tbs, 7)
    key
  end

  defp subject_attribute({:Certificate, tbs, _, _}, oid) do
    {:rdnSequence, rdns} = elem(tbs, 6)

    Enum.find_value(rdns, fn rdn ->
      Enum.find_value(rdn, fn
        {:AttributeTypeAndValue, ^oid, value} -> attribute_text(value)
        _attribute -> nil
      end)
    end)
  end

  defp attribute_text({:utf8String, text}), do: if(String.valid?(text), do: text)
  defp attribute_text({:printableString, text}), do: to_string(text)
  # Attributes outside X.520, such as organizationIdentifier, arrive still encoded.
  defp attribute_text({:asn1_OPENTYPE, <<tag, length, text::binary-size(length)>>}) when tag in [12, 19], do: text

  defp attribute_text(text) when is_list(text), do: to_string(text)
  defp attribute_text(_value), do: nil

  defp text("u:" <> text), do: text
  defp text(_value), do: nil

  # PDF dates look like D:20240924130440+02'00'.
  defp signing_time("u:" <> date) do
    with [_match, year, month, day, hour, minute, second | offset] <-
           Regex.run(
             ~r/^D:(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(?:([+-])(\d{2})'(\d{2}))?/,
             date
           ),
         {:ok, naive} <-
           NaiveDateTime.new(
             String.to_integer(year),
             String.to_integer(month),
             String.to_integer(day),
             String.to_integer(hour),
             String.to_integer(minute),
             String.to_integer(second)
           ) do
      naive |> DateTime.from_naive!("Etc/UTC") |> DateTime.shift(second: -offset_seconds(offset))
    else
      _error -> nil
    end
  end

  defp signing_time(_value), do: nil

  defp offset_seconds([sign, hours, minutes]) do
    seconds = String.to_integer(hours) * 3600 + String.to_integer(minutes) * 60
    if sign == "-", do: -seconds, else: seconds
  end

  defp offset_seconds(_utc), do: 0
end
