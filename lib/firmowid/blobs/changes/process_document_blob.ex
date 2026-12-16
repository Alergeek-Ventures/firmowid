defmodule Firmowid.Blobs.Changes.ProcessDocumentBlob do
  @moduledoc false
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Blobs.Blob
  alias Firmowid.Degradation
  alias Firmowid.Invoicing.Services.OpenAIDocumentExtraction
  alias Firmowid.S3Client
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, blob ->
      actor = %SystemActor{
        org_id: blob.organization_id,
        role: :document_blob_processor,
        blob_id: blob.id
      }

      scope = %Scope{actor: actor, tenant: blob.organization_id}
      opts = [scope: scope]

      case run_processing(blob, opts) do
        :ok ->
          {:ok, blob}

        {:error, reason} ->
          failure = failure(reason, blob)

          # A document the model cannot read is the uploader's own file, and they are told why;
          # anything else, such as OpenAI or storage failing, only leaves a failed upload behind.
          if failure.error_code == "processing_failed" and not unusable_document?(reason),
            do: Degradation.report(reason, :document_processing)

          with {:ok, _failed_blob} <- update_failed_blob(blob, failure, opts) do
            {:ok, blob}
          end
      end
    end)
  end

  defp run_processing(blob, opts) do
    with {:ok, blob} <- ensure_processing(blob, opts),
         {:ok, document} <- load_document(blob),
         :ok <- process_document_blob(blob.processing_target, document, blob, opts),
         {:ok, _updated_blob} <- mark_succeeded(blob, opts) do
      :ok
    end
  end

  # Register new processing targets in process_document_blob and invalid_document_error_message functions

  defp process_document_blob(:cost_invoice, document, blob, opts),
    do: Firmowid.Blobs.Utils.ProcessCostInvoiceBlob.run_processing(document, blob, opts)

  defp process_document_blob(:employment_contract, document, blob, opts),
    do: Firmowid.Blobs.Utils.ProcessEmploymentContractBlob.run_processing(document, blob, opts)

  defp process_document_blob(_, _document, _blob, _opts), do: {:error, :unsupported_processing_target}

  # Failures are stored as English msgids and translated where they are shown,
  # in the language of the person looking at them.
  defp invalid_document_error_message(:cost_invoice),
    do: gettext_noop("The file does not contain the data required for a cost invoice.")

  defp invalid_document_error_message(:employment_contract),
    do: gettext_noop("Upload a contract, an employee declaration or a payroll document.")

  defp ensure_processing(blob, opts) do
    blob
    |> Ash.Changeset.for_update(:mark_processing, %{}, opts)
    |> Ash.update(opts)
  end

  @doc """
  Reads a stored blob's file from S3 as a document for `OpenAIDocumentExtraction`.

  The object key ends with the extension of the type the file was stored as. A file
  the browser gave an unknown type is stored as a download (`.bin`), though the
  upload accepted it by its name, which then tells the type.
  """
  @spec load_document(%{
          :blob_path => String.t(),
          :original_filename => String.t(),
          optional(atom()) => any()
        }) ::
          {:ok, OpenAIDocumentExtraction.document()} | {:error, term()}
  def load_document(blob) do
    content_type =
      case MIME.from_path(blob.blob_path) do
        "application/octet-stream" -> MIME.from_path(blob.original_filename)
        content_type -> content_type
      end

    with {:ok, data} <- S3Client.get_object(blob.blob_path) do
      {:ok, %{data: data, content_type: content_type}}
    end
  end

  defp mark_succeeded(blob, opts) do
    blob
    |> Ash.Changeset.for_update(:mark_processing_succeeded, %{}, opts)
    |> Ash.update(opts)
  end

  defp failure(:invalid_document, blob) do
    %{
      error: ":invalid_document",
      error_code: "invalid_document",
      error_message: invalid_document_error_message(blob.processing_target)
    }
  end

  defp failure({:invalid_document, unreadable_fields}, blob) do
    Map.put(failure(:invalid_document, blob), :unreadable_fields, unreadable_fields)
  end

  defp failure({:duplicate_ksef_invoice, cost_invoice_id}, _blob) do
    %{
      error: ":duplicate_ksef_invoice",
      error_code: "duplicate_ksef_invoice",
      error_message: gettext_noop("This KSeF invoice is already in the system."),
      cost_invoice_id: cost_invoice_id
    }
  end

  defp failure(:missing_salary_metadata, _blob) do
    %{
      error: ":missing_salary_metadata",
      error_code: "missing_salary_metadata",
      error_message: gettext_noop("Could not extract the salary data from the contract.")
    }
  end

  defp failure(reason, _blob) do
    %{
      error: inspect(reason),
      error_code: "processing_failed",
      error_message: gettext_noop("Could not process the file.")
    }
  end

  # Data read from the document that its record refuses, such as a date that does not exist.
  defp unusable_document?(%Ash.Error.Invalid{}), do: true
  defp unusable_document?({:invalid_date, _field}), do: true
  defp unusable_document?(_reason), do: false

  defp update_failed_blob(blob, failure, opts) do
    case Blob
         |> Ash.Query.filter(id == ^blob.id)
         |> Ash.read_one(opts) do
      {:ok, nil} ->
        {:error, :blob_not_found}

      {:ok, blob_record} ->
        blob_record
        |> Ash.Changeset.for_update(:mark_processing_failed, failure, opts)
        |> Ash.update(opts)

      {:error, error} ->
        {:error, error}
    end
  end
end
