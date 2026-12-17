defmodule Firmowid.Blobs.PdfSignatureTest do
  @moduledoc false
  use ExUnit.Case, async: true

  import Firmowid.PdfSignatureFixtures

  alias Firmowid.Blobs.PdfSignature

  test "an unsigned PDF has no signatures" do
    assert {:ok, []} = PdfSignature.verify(unsigned_pdf_path())
  end

  test "describes another signature whose digest matches without checking its signer" do
    assert {:ok,
            [
              %{
                kind: :unverified,
                signer_name: "Jan Kowalski",
                signed_at: ~U[2026-12-16 11:00:00Z]
              }
            ]} =
             PdfSignature.verify(signed_pdf_path(:self_signed))
  end

  test "does not block another signature followed by changes" do
    path = signed_pdf_path(:self_signed, append: "1 0 obj\n(changed)\nendobj\n%%EOF\n")

    assert {:ok, [%{kind: :unchecked}]} = PdfSignature.verify(path)
  end

  test "rejects a Trusted Profile seal whose signature value does not match" do
    assert {:error, :invalid_signature} =
             PdfSignature.verify(signed_pdf_path(:trusted_profile_forgery))
  end
end
