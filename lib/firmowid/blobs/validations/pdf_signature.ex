defmodule Firmowid.Blobs.Validations.PdfSignature do
  @moduledoc """
  Ash validation that rejects an uploaded PDF whose electronic signature is broken or
  was followed by changes. Unsigned PDFs, PDFs that cannot be read and other files, such
  as scans, pass: only a signature shown to be wrong blocks the upload.
  """
  use Ash.Resource.Validation

  alias Firmowid.Blobs.PdfSignature

  @impl true
  def init(opts), do: {:ok, Keyword.put_new(opts, :argument, :upload_path)}

  @impl true
  def validate(changeset, opts, _context) do
    with path when is_binary(path) <- Ash.Changeset.get_argument(changeset, opts[:argument]),
         true <- PdfSignature.pdf?(path),
         {:error, reason} when reason != :unreadable <- PdfSignature.verify(path) do
      {:error, field: opts[:argument], message: PdfSignature.error_message(reason)}
    else
      _valid_unreadable_or_not_pdf -> :ok
    end
  end
end
