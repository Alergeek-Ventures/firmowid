defmodule Firmowid.PdfSignatureFixtures do
  @moduledoc """
  Builds one-page PDFs with an embedded PAdES signature for tests.

  A valid podpis zaufany needs the ministry's private key, so the Trusted Profile
  signature here carries the ministry's public seal certificate with a signature value
  that does not match it.
  """

  @seal_certificate_path Path.join(__DIR__, "trusted_profile_seal.der")
  @contents_length 8192

  @signed_data {1, 2, 840, 113_549, 1, 7, 2}
  @data {1, 2, 840, 113_549, 1, 7, 1}
  @sha256 {2, 16, 840, 1, 101, 3, 4, 2, 1}
  @sha256_with_rsa {1, 2, 840, 113_549, 1, 1, 11}

  @doc "Writes an unsigned PDF to a temporary file and returns its path."
  @spec unsigned_pdf_path() :: String.t()
  def unsigned_pdf_path, do: write(pdf(""))

  @doc """
  Writes a PDF signed on 16.12.2026 by "Jan Kowalski" and returns its path. `signer` is
  `:trusted_profile_forgery` (the ministry's seal certificate, wrong signature value) or
  `:self_signed` (a fresh self-signed certificate). `append:` adds bytes after the signature.
  """
  @spec signed_pdf_path(:trusted_profile_forgery | :self_signed, keyword()) :: String.t()
  def signed_pdf_path(signer, opts \\ []) do
    placeholder = "<" <> String.duplicate("0", @contents_length) <> ">"

    unsigned =
      pdf("""
      5 0 obj
      << /Type /Sig /Filter /Adobe.PPKLite /SubFilter /ETSI.CAdES.detached /Name (Jan Kowalski) /M (D:20261216120000+01'00') /ByteRange [0 0000000000 0000000000 0000000000] /Contents #{placeholder} >>
      endobj
      """)

    {gap_start, _length} = :binary.match(unsigned, placeholder)
    gap_end = gap_start + byte_size(placeholder)

    byte_range =
      Enum.map_join([gap_start, gap_end, byte_size(unsigned) - gap_end], " ", &pad/1)

    pdf = String.replace(unsigned, "[0 0000000000 0000000000 0000000000]", "[0 #{byte_range}]")

    signed_bytes =
      binary_part(pdf, 0, gap_start) <> binary_part(pdf, gap_end, byte_size(pdf) - gap_end)

    contents =
      signed_bytes
      |> cms(signer)
      |> Base.encode16(case: :lower)
      |> String.pad_trailing(@contents_length, "0")

    write(String.replace(pdf, placeholder, "<#{contents}>") <> Keyword.get(opts, :append, ""))
  end

  defp pad(number), do: number |> Integer.to_string() |> String.pad_leading(10, "0")

  defp cms(signed_bytes, signer) do
    {certificate, sign} = signer(signer)
    {:Certificate, tbs, _, _} = certificate

    attributes = [
      {:Attribute, {1, 2, 840, 113_549, 1, 9, 3}, [@data]},
      {:Attribute, {1, 2, 840, 113_549, 1, 9, 4}, [:crypto.hash(:sha256, signed_bytes)]}
    ]

    signer_info =
      {:SignerInfo, :v1, {:issuerAndSerialNumber, {:IssuerAndSerialNumber, elem(tbs, 4), elem(tbs, 2)}},
       {:DigestAlgorithmIdentifier, @sha256, :asn1_NOVALUE}, attributes,
       {:SignatureAlgorithmIdentifier, @sha256_with_rsa, :asn1_NOVALUE},
       sign.(:public_key.der_encode(:SignedAttributes, attributes)), :asn1_NOVALUE}

    signed_data =
      {:SignedData, :v1, [{:DigestAlgorithmIdentifier, @sha256, :asn1_NOVALUE}],
       {:EncapsulatedContentInfo, @data, :asn1_NOVALUE}, [{:certificate, certificate}], :asn1_NOVALUE, [signer_info]}

    :public_key.der_encode(:ContentInfo, {:ContentInfo, @signed_data, signed_data})
  end

  defp signer(:trusted_profile_forgery) do
    certificate = :public_key.der_decode(:Certificate, File.read!(@seal_certificate_path))
    {certificate, fn _attributes -> :crypto.strong_rand_bytes(256) end}
  end

  defp signer(:self_signed) do
    %{cert: der, key: key} =
      :public_key.pkix_test_root_cert(~c"Jan Kowalski", key: {:rsa, 2048, 65_537})

    {:public_key.der_decode(:Certificate, der), &:public_key.sign(&1, :sha256, key)}
  end

  # Objects 1-4 are the document; signature_object, when given, is object 5.
  defp pdf(signature_object) do
    field =
      if signature_object == "", do: "", else: " /AcroForm << /Fields [4 0 R] /SigFlags 3 >>"

    annotations = if signature_object == "", do: "", else: " /Annots [4 0 R]"

    objects =
      Enum.reject(
        [
          "1 0 obj\n<< /Type /Catalog /Pages 2 0 R#{field} >>\nendobj\n",
          "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n",
          "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 200]#{annotations} >>\nendobj\n",
          "4 0 obj\n<< /Type /Annot /Subtype /Widget /FT /Sig /T (Signature1) /V 5 0 R /Rect [0 0 0 0] /P 3 0 R >>\nendobj\n",
          signature_object
        ],
        &(&1 == "")
      )

    header = "%PDF-1.7\n"

    {body, offsets} =
      Enum.reduce(objects, {header, []}, fn object, {body, offsets} ->
        {body <> object, [byte_size(body) | offsets]}
      end)

    offsets = Enum.reverse(offsets)
    xref_entries = Enum.map_join(offsets, &(pad(&1) <> " 00000 n \n"))

    body <>
      "xref\n0 #{length(offsets) + 1}\n0000000000 65535 f \n" <>
      xref_entries <>
      "trailer\n<< /Size #{length(offsets) + 1} /Root 1 0 R >>\nstartxref\n#{byte_size(body)}\n%%EOF\n"
  end

  # sobelow_skip ["Traversal.FileModule"]
  # The path is a fresh temporary file from Briefly, not user input.
  defp write(pdf) do
    path = Briefly.create!(extname: ".pdf")
    File.write!(path, pdf)
    path
  end
end
