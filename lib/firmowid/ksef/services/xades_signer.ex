defmodule Firmowid.Ksef.Services.XadesSigner do
  @moduledoc """
  Creates enveloped XAdES Baseline-B signatures for KSeF authentication.

  The signer accepts an X.509 certificate and a matching private key as PEM
  binaries. RSA keys use RSA-SHA256, while KSeF EC keys use ECDSA-SHA256 with
  the XMLDSig `R || S` fixed-width signature encoding required for P-256.

  `sign_core` provides the XAdES qualifying properties, XMLDSig builders, and
  exclusive XML canonicalization. EC signing is completed locally because
  `sign_core` 0.1.x does not yet expose an ES256 XML signing path.
  """

  alias SignCore.X509, as: SignCoreX509
  alias SignCore.XML.Builder
  alias SignCore.XML.Canonicalizer
  alias SignCore.XML.XAdES

  @ecdsa_sha256_uri "http://www.w3.org/2001/04/xmldsig-more#ecdsa-sha256"
  @p256_oid {1, 2, 840, 10_045, 3, 1, 7}

  # JOSE emits 600,000 PBKDF2 iterations by default. Allow those keys while
  # bounding OTP's Erlang KDF and its cipher-sized output. PBES1 also copies
  # all preceding hashes on every iteration.
  @max_pbkdf2_iterations 1_000_000
  @max_pbes1_iterations 4_096
  @pbe_ciphers %{
    ~c"DES-CBC" => {{1, 3, 14, 3, 2, 7}, 8, 8},
    ~c"DES-EDE3-CBC" => {{1, 2, 840, 113_549, 3, 7}, 24, 8},
    ~c"RC2-CBC" => {{1, 2, 840, 113_549, 3, 2}, 16, 8},
    ~c"AES-128-CBC" => {{2, 16, 840, 1, 101, 3, 4, 1, 2}, 16, 16},
    ~c"AES-192-CBC" => {{2, 16, 840, 1, 101, 3, 4, 1, 22}, 24, 16},
    ~c"AES-256-CBC" => {{2, 16, 840, 1, 101, 3, 4, 1, 42}, 32, 16}
  }

  @typedoc "Stable errors returned while loading credentials or producing XAdES."
  @type error_reason ::
          :invalid_certificate
          | :invalid_private_key
          | :private_key_password_required
          | :certificate_key_mismatch
          | :certificate_expired
          | :certificate_not_yet_valid
          | :certificate_validity_unparseable
          | :rsa_key_too_short
          | :unsupported_ec_curve
          | :unsupported_key_algorithm
          | {:xml, term()}
          | term()

  @doc """
  Signs `xml` with the supplied PEM certificate and private key.

  `private_key_password` may be `nil` or an empty string for an unencrypted
  key.
  """
  @spec sign(binary(), binary(), binary(), binary() | nil) ::
          {:ok, binary()} | {:error, error_reason()}
  def sign(xml, certificate_pem, private_key_pem, private_key_password)
      when is_binary(xml) and is_binary(certificate_pem) and is_binary(private_key_pem) do
    # this whole code in a future could be replace by SingCore.XML.sign, but currently it does not support ES256
    with {:ok, {certificate_der, sign_core_certificate, private_key, algorithm}} <-
           load_credentials(certificate_pem, private_key_pem, private_key_password) do
      build_signature(xml, certificate_der, sign_core_certificate, private_key, algorithm)
    end
  end

  @doc """
  Checks that the credentials can sign: the certificate is valid now, the
  private key opens with the password, has a supported algorithm and belongs to
  the certificate.
  """
  @spec validate_credentials(binary(), binary(), binary() | nil) :: :ok | {:error, error_reason()}
  def validate_credentials(certificate_pem, private_key_pem, private_key_password)
      when is_binary(certificate_pem) and is_binary(private_key_pem) do
    with {:ok, _credentials} <-
           load_credentials(certificate_pem, private_key_pem, private_key_password) do
      :ok
    end
  end

  @doc """
  Describes a private key PEM for diagnostics without decrypting it: the PEM entries it holds,
  the key's encryption and, for PKCS#8 encryption, the key derivation's work factor and PRF.
  """
  @spec describe_private_key(binary()) :: %{atom() => String.t() | integer()}
  def describe_private_key(pem) do
    entries = :public_key.pem_decode(pem)
    key = Enum.find(entries, &(elem(&1, 0) in [:RSAPrivateKey, :ECPrivateKey, :PrivateKeyInfo]))

    Map.merge(
      %{key_format: Enum.map_join(entries, ",", &Atom.to_string(elem(&1, 0)))},
      describe_encryption(key)
    )
  rescue
    # OTP refuses to decode a PEM with an encryption it does not know, e.g. Camellia.
    _error in [ArgumentError, MatchError, FunctionClauseError, CaseClauseError] ->
      labels =
        ~r/^-----BEGIN ([A-Z0-9 ]{1,40})-----/m
        |> Regex.scan(pem, capture: :all_but_first)
        |> Enum.join(",")

      %{key_format: "unparseable:" <> labels}
  end

  defp describe_encryption(nil), do: %{}
  defp describe_encryption({_type, _data, :not_encrypted}), do: %{key_encryption: "none"}

  defp describe_encryption(
         {_type, _data,
          {cipher,
           {:"PBES2-params",
            {:"PBES2-params_keyDerivationFunc", _kdf, {:"PBKDF2-params", _salt, iterations, _length, prf}}, _scheme}}}
       ) do
    %{
      key_encryption: to_string(cipher),
      key_kdf_iterations: iterations,
      key_kdf_prf: prf_name(prf)
    }
  end

  defp describe_encryption({_type, _data, {cipher, _parameters}}), do: %{key_encryption: to_string(cipher)}

  defp prf_name({_record, {1, 2, 840, 113_549, 2, 7}, _parameters}), do: "hmacWithSHA1"
  defp prf_name({_record, {1, 2, 840, 113_549, 2, 9}, _parameters}), do: "hmacWithSHA256"
  defp prf_name({_record, {1, 2, 840, 113_549, 2, 10}, _parameters}), do: "hmacWithSHA384"
  defp prf_name({_record, {1, 2, 840, 113_549, 2, 11}, _parameters}), do: "hmacWithSHA512"

  defp prf_name({_record, oid, _parameters}) when is_tuple(oid), do: oid |> Tuple.to_list() |> Enum.join(".")

  # PKCS#5 makes hmacWithSHA1 the default PRF, which DER encoding leaves out.
  defp prf_name(_default), do: "hmacWithSHA1"

  defp load_credentials(certificate_pem, private_key_pem, private_key_password) do
    with {:ok, certificate} <- X509.Certificate.from_pem(certificate_pem),
         :ok <- validate_certificate(certificate),
         certificate_der = X509.Certificate.to_der(certificate),
         {:ok, sign_core_certificate} <- SignCoreX509.from_der(certificate_der),
         {:ok, private_key} <- decode_private_key(private_key_pem, private_key_password),
         {:ok, algorithm} <- validate_key(private_key),
         :ok <- validate_key_pair(certificate, private_key) do
      {:ok, {certificate_der, sign_core_certificate, private_key, algorithm}}
    end
  end

  defp decode_private_key(pem, password) do
    encrypted? = encrypted_private_key_pem?(pem)

    result =
      if encrypted? and not is_binary(password) do
        {:error, :private_key_password_required}
      else
        with :ok <- validate_pem_parameters(pem) do
          decode_validated_private_key(pem, password, encrypted?)
        end
      end

    case result do
      {:error, :malformed} ->
        {:error, :invalid_private_key}

      result ->
        result
    end
  end

  defp validate_pem_parameters(pem) do
    # Native PEM decoding exposes the KDF records without deriving any key.
    pem
    |> :public_key.pem_decode()
    |> Enum.find(&(elem(&1, 0) in [:RSAPrivateKey, :ECPrivateKey, :PrivateKeyInfo]))
    |> case do
      nil ->
        {:error, :invalid_private_key}

      entry ->
        if bounded_pem_entry?(entry), do: :ok, else: {:error, :invalid_private_key}
    end
  rescue
    _error in [ArgumentError, MatchError, FunctionClauseError, CaseClauseError] ->
      {:error, :invalid_private_key}
  end

  defp bounded_pem_entry?({_type, _data, :not_encrypted}), do: true

  defp bounded_pem_entry?({_type, _data, {cipher, parameters}}) do
    case Map.fetch(@pbe_ciphers, cipher) do
      {:ok, {oid, key_length, iv_length}} ->
        bounded_kdf?(parameters, oid, key_length, iv_length)

      :error ->
        false
    end
  end

  defp bounded_pem_entry?(_entry), do: false

  defp bounded_kdf?(
         {:"PBES2-params",
          {:"PBES2-params_keyDerivationFunc", {1, 2, 840, 113_549, 1, 5, 12},
           {:"PBKDF2-params", {:specified, salt}, iterations, length, _prf}}, {:"PBES2-params_encryptionScheme", oid, _}},
         oid,
         key_length,
         _iv_length
       ) do
    is_binary(salt) and is_integer(iterations) and iterations in 1..@max_pbkdf2_iterations and
      length in [:asn1_NOVALUE, key_length]
  end

  defp bounded_kdf?({{:PBEParameter, salt, iterations}, hash}, oid, _key_length, _iv_length) do
    oid in [{1, 3, 14, 3, 2, 7}, {1, 2, 840, 113_549, 3, 2}] and
      hash in [:md5, :sha] and is_binary(salt) and byte_size(salt) == 8 and
      is_integer(iterations) and iterations in 1..@max_pbes1_iterations
  end

  # Traditional encrypted PEM carries an IV, not an uploaded KDF work factor.
  defp bounded_kdf?(iv, _oid, _key_length, iv_length) when is_binary(iv), do: byte_size(iv) == iv_length

  defp bounded_kdf?(_parameters, _oid, _key_length, _iv_length), do: false

  defp decode_validated_private_key(pem, password, encrypted?) do
    if encrypted? do
      X509.PrivateKey.from_pem(pem, password: password)
    else
      X509.PrivateKey.from_pem(pem)
    end
  rescue
    _error in [
      ArgumentError,
      MatchError,
      FunctionClauseError,
      CaseClauseError,
      UnicodeConversionError
    ] ->
      {:error, :invalid_private_key}

    error in ErlangError ->
      case error.original do
        :notsup ->
          {:error, :invalid_private_key}

        {reason, _source, _message} when reason in [:badarg, :notsup] ->
          {:error, :invalid_private_key}

        _unexpected ->
          reraise error, __STACKTRACE__
      end
  end

  defp encrypted_private_key_pem?(pem),
    do:
      String.contains?(pem, "-----BEGIN ENCRYPTED PRIVATE KEY-----") or
        Regex.match?(~r/^Proc-Type:\s*4,ENCRYPTED\s*$/mi, pem)

  defp validate_certificate(certificate) do
    {:Validity, not_before, not_after} = X509.Certificate.validity(certificate)

    now = DateTime.utc_now()
    not_before = X509.DateTime.to_datetime(not_before)
    not_after = X509.DateTime.to_datetime(not_after)

    cond do
      DateTime.before?(now, not_before) -> {:error, :certificate_not_yet_valid}
      DateTime.after?(now, not_after) -> {:error, :certificate_expired}
      true -> :ok
    end
  end

  defp validate_key(
         {:RSAPrivateKey, _version, modulus, _public_exponent, _private_exponent, _prime1, _prime2, _exponent1,
          _exponent2, _coefficient, _other_prime_infos}
       ) do
    modulus_bit_size = modulus |> :binary.encode_unsigned() |> bit_size()

    if modulus_bit_size >= 2048 do
      {:ok, :rsa}
    else
      {:error, :rsa_key_too_short}
    end
  end

  defp validate_key({:ECPrivateKey, _version, _key, {:namedCurve, @p256_oid}, _public_key, _attributes}), do: {:ok, :ec}

  defp validate_key({:ECPrivateKey, _version, _key, _parameters, _public_key, _attributes}),
    do: {:error, :unsupported_ec_curve}

  defp validate_key(_private_key), do: {:error, :unsupported_key_algorithm}

  defp validate_key_pair(certificate, private_key) do
    certificate_public_key = X509.Certificate.public_key(certificate)
    private_public_key = X509.PublicKey.derive(private_key)

    if private_public_key == certificate_public_key do
      :ok
    else
      {:error, :certificate_key_mismatch}
    end
  rescue
    _error -> {:error, :certificate_key_mismatch}
  end

  defp build_signature(xml, certificate_der, certificate, private_key, algorithm) do
    with {:ok, root} <- Canonicalizer.parse(xml),
         {:ok, document_canonical} <- Canonicalizer.canonicalize(root),
         signature_id = "id-" <> Builder.random_id(),
         signed_properties_id = "xades-" <> Builder.random_id(),
         {:ok, qualifying_properties} <-
           XAdES.qualifying_properties(
             signature_id: signature_id,
             signed_properties_id: signed_properties_id,
             leaf_cert: certificate,
             signing_time: DateTime.utc_now()
           ),
         {:ok, signed_properties_canonical} <-
           canonicalize_signed_properties(qualifying_properties),
         signed_info =
           build_signed_info(
             document_canonical,
             signed_properties_canonical,
             signed_properties_id,
             algorithm
           ),
         {:ok, signed_info_root} <- Canonicalizer.parse(signed_info),
         {:ok, signed_info_canonical} <- Canonicalizer.canonicalize(signed_info_root),
         {:ok, signature_value} <- sign_xml_dsig(signed_info_canonical, private_key, algorithm) do
      signature =
        Builder.signature(
          signed_info,
          Base.encode64(signature_value),
          [Base.encode64(certificate_der)],
          qualifying_properties,
          signature_id: signature_id
        )

      splice_signature(xml, root, signature)
    end
  end

  defp canonicalize_signed_properties(qualifying_properties) do
    with {:ok, root} <- Canonicalizer.parse(qualifying_properties),
         {:ok, signed_properties} <- find_signed_properties(root) do
      Canonicalizer.canonicalize(signed_properties)
    end
  end

  defp find_signed_properties({:xmlElement, _, _, _, _, _, _, _, content, _, _, _}) do
    element =
      Enum.find(content, fn
        {:xmlElement, name, _, _, _, _, _, _, _, _, _, _} ->
          name |> Atom.to_string() |> String.ends_with?("SignedProperties")

        _ ->
          false
      end)

    case element do
      nil -> {:error, {:xml, :signed_properties_not_found}}
      element -> {:ok, element}
    end
  end

  defp build_signed_info(document, signed_properties, signed_properties_id, algorithm) do
    document_reference =
      Builder.reference(
        "",
        [Builder.transform_envelope_uri(), Builder.c14n_exclusive_uri()],
        digest(document)
      )

    properties_reference =
      Builder.reference(
        "##{signed_properties_id}",
        [Builder.c14n_exclusive_uri()],
        digest(signed_properties),
        type: Builder.reference_xades_signed_properties_type()
      )

    signed_info = Builder.signed_info([document_reference, properties_reference], :RS256)

    case algorithm do
      :rsa ->
        signed_info

      :ec ->
        String.replace(
          signed_info,
          Builder.signature_method_uri(:RS256),
          @ecdsa_sha256_uri
        )
    end
  end

  defp digest(data), do: data |> then(&:crypto.hash(:sha256, &1)) |> Base.encode64()

  defp sign_xml_dsig(data, private_key, algorithm) do
    signature = :public_key.sign(data, :sha256, private_key)

    case algorithm do
      :rsa -> {:ok, signature}
      :ec -> ecdsa_der_to_xml_dsig(signature)
    end
  end

  defp ecdsa_der_to_xml_dsig(der) do
    {:"ECDSA-Sig-Value", r, s} = :public_key.der_decode(:"ECDSA-Sig-Value", der)

    with {:ok, r} <- encode_fixed_width_integer(r, 32),
         {:ok, s} <- encode_fixed_width_integer(s, 32) do
      {:ok, r <> s}
    end
  rescue
    _error -> {:error, :invalid_ecdsa_signature}
  end

  defp encode_fixed_width_integer(integer, width) do
    encoded = :binary.encode_unsigned(integer)

    if byte_size(encoded) <= width do
      {:ok, :binary.copy(<<0>>, width - byte_size(encoded)) <> encoded}
    else
      {:error, :integer_too_wide}
    end
  end

  defp splice_signature(xml, root, signature) do
    root_name = root |> elem(1) |> Atom.to_string()
    closing_tag = "</#{root_name}>"

    case xml |> :binary.matches(closing_tag) |> List.last() do
      {position, length} ->
        prefix = binary_part(xml, 0, position)
        suffix_position = position + length
        suffix = binary_part(xml, suffix_position, byte_size(xml) - suffix_position)
        {:ok, prefix <> signature <> closing_tag <> suffix}

      nil ->
        {:error, {:xml, :root_tag_not_found}}
    end
  end
end
