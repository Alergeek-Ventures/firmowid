defmodule Firmowid.Invoicing.Services.CostInvoiceFile do
  @moduledoc """
  Adds a cost invoice from a file's bytes, for callers that did not upload it in Fakturowanie. The
  file goes the way of one uploaded there: `Firmowid.Blobs.create_or_retry_cost_invoice_blob/4`
  stores it and it is read in the background, and a named transaction takes the invoice when they
  match (`Firmowid.Invoicing.InvoiceMatching.match_cost_invoice_to_transaction/3`).
  """

  alias Ash.Error.Action.InvalidArgument
  alias Firmowid.Blobs
  alias Firmowid.Blobs.UploadFingerprint
  alias Firmowid.Invoicing.InvoiceMatching

  # The web upload accepts the same types (FirmowidWeb.Invoicing.Components.CostInvoiceUpload).
  @content_types %{
    "application/pdf" => ".pdf",
    "image/png" => ".png",
    "image/jpeg" => ".jpg",
    "image/webp" => ".webp",
    "image/gif" => ".gif"
  }

  @doc "Returns the type of a file that can be read as a cost invoice; an unnamed type is judged by the file name."
  @spec content_type(String.t() | nil, String.t() | nil) ::
          {:ok, String.t()} | {:error, Exception.t()}
  def content_type(named, file_name) do
    content_type = if named in [nil, ""], do: MIME.from_path(file_name || ""), else: named

    if Map.has_key?(@content_types, content_type) do
      {:ok, content_type}
    else
      invalid("Send a PDF or an image (PNG, JPG, WEBP or GIF) of the invoice.")
    end
  end

  @doc """
  Stores the file and starts reading it, or finds the invoice it already is. Takes a `scope` and
  optionally a `transaction_id` and the id of a file that could not be read and that this one `replaces`.
  """
  @spec add(binary(), String.t(), String.t() | nil, keyword()) ::
          {:ok, {:reading, blob_id :: String.t()} | {:already_added, cost_invoice_id :: String.t()}}
          | {:error, Exception.t()}
  # sobelow_skip ["Traversal.FileModule"]
  # path comes from Plug.Upload.random_file!/1, a new file in the temporary directory;
  # nothing the client sends reaches it, the file name included.
  def add(data, content_type, file_name, opts) do
    scope = Keyword.fetch!(opts, :scope)
    transaction_id = opts[:transaction_id]
    path = Plug.Upload.random_file!("cost_invoice")

    try do
      File.write!(path, data)

      with :ok <- check_image(path, content_type) do
        path
        |> Blobs.create_or_retry_cost_invoice_blob(content_type, named(file_name, content_type),
          scope: scope,
          replaces: opts[:replaces],
          processing_metadata: if(transaction_id, do: %{"transaction_id" => transaction_id}, else: %{})
        )
        |> result(transaction_id, fn ->
          checksum = UploadFingerprint.normalized_checksum(path, content_type, :cost_invoice)
          Blobs.find_blob_by_checksum(checksum, scope: scope)
        end)
      end
    after
      File.rm(path)
    end
  end

  @doc "The error of a file the client can fix or replace; the client sees the message."
  @spec invalid(String.t()) :: {:error, Exception.t()}
  def invalid(message), do: {:error, InvalidArgument.exception(field: :file, message: message)}

  # Storing an image shrinks it, which raises on a file that only has an image's name.
  defp check_image(_path, "application/pdf"), do: :ok

  defp check_image(path, _image) do
    case Image.open(path) do
      {:ok, _image} ->
        :ok

      {:error, _reason} ->
        invalid("The file is damaged or is not an image. Add the invoice as a PDF or another image.")
    end
  end

  defp result({:ok, {:existing_cost_invoice, cost_invoice}}, transaction_id, _stored) do
    if transaction_id do
      InvoiceMatching.match_cost_invoice_to_transaction(
        cost_invoice.id,
        transaction_id,
        InvoiceMatching.matcher_scope(cost_invoice.organization_id)
      )
    end

    {:ok, {:already_added, cost_invoice.id}}
  end

  defp result({:ok, %{id: id}}, _transaction_id, _stored), do: {:ok, {:reading, id}}

  # The same file is being read already, or its earlier read failed and starts again.
  defp result({:ok, _requeued}, _transaction_id, stored) do
    case stored.() do
      {:ok, blob} -> {:ok, {:reading, blob.id}}
      {:error, :not_found} -> invalid("Could not read the file. Add it again.")
    end
  end

  defp result({:error, :blob_already_exists}, _transaction_id, _stored),
    do: invalid("This file is already in Firmowid, though not as a cost invoice.")

  defp result({:error, error}, _transaction_id, _stored), do: {:error, error}

  defp named(name, _content_type) when is_binary(name) and name != "", do: name
  defp named(_unnamed, content_type), do: "invoice" <> Map.fetch!(@content_types, content_type)
end
