defmodule Firmowid.Blobs do
  @moduledoc """
  Ash domain for blob storage.

  Manages file uploads to S3, presigned URL generation, and blob lifecycle.
  Blobs are organization-scoped binary objects (PDFs, images, XML files) used
  by cost invoices, hours records, avatars, and other features.
  """
  use Ash.Domain, extensions: [AshAi]

  alias Ash.Error.Changes.InvalidAttribute
  alias Ash.Error.Changes.InvalidChanges
  alias Ash.Error.Changes.StaleRecord
  alias Ash.Error.Invalid
  alias Firmowid.Blobs.Blob
  alias Firmowid.Blobs.UploadFingerprint
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Scope
  alias Firmowid.SystemActor

  require Ash.Expr
  require Ash.Query

  tools do
    tool :list_files, Blob, :list do
      annotations title: "List uploaded files",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Files in the uploaded documents list: for a member their own employment contract uploads, for an administrator every file in the organization. " <>
                    "original_filename is the name as uploaded. processing_target is none, cost_invoice or employment_contract, and processing_state is pending, processing, succeeded or failed, so a failed state means the upload was not processed into a document. document? is true when the file is a document upload (its processing target is not none) or a record other than an avatar holds it. Join a file to the record holding it, such as a cost invoice or an employment contract, by matching this id to that record blob_id. No file content, storage path, checksum or download address is returned."

      select [
        :id,
        :original_filename,
        :processing_target,
        :processing_state,
        :picture_variants_failed,
        :inserted_at,
        :updated_at
      ]

      load [:document?]
    end

    tool :list_processing_files, Blob, :list_processing do
      annotations title: "List files being processed",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Uploaded files still waiting to be read or being read, with processing_state pending or processing. " <>
                    "Pass processing_target cost_invoice or employment_contract, and optionally transaction_id to only get files sent from that bank transaction page. A file missing here has finished processing, failed, been removed after failing, or is not visible to the caller: cost invoice uploads appear for invoicing, accountant and administrator roles, employment contract uploads for administrators. Fields are as in list_files."

      select [
        :id,
        :original_filename,
        :processing_target,
        :processing_state,
        :picture_variants_failed,
        :inserted_at,
        :updated_at
      ]

      load [:document?]
    end

    tool :list_unread_cost_invoice_files, Blob, :list_unread_cost_files do
      annotations title: "List cost invoice files that could not be read",
                  read_only_hint: true,
                  destructive_hint: false,
                  open_world_hint: false

      description "Files sent as cost invoices that Firmowid could not read, so their cost is not in Firmowid yet. " <>
                    "unread_reason says why, updated_at when it last failed. When the reason is \"Could not process the file.\", " <>
                    "reading failed on the way: offer read_cost_invoice_file_again. Any other reason is about the file " <>
                    "itself: ask the user for a sharper photo or the original PDF and add it with replaces_file_id set to this " <>
                    "id, which takes the old file off the list. A file waits here and in the inbox (/skrzynka) for 14 days, then it is " <>
                    "deleted. This tool changes nothing."

      select [:id, :original_filename, :inserted_at, :updated_at]
      load [:unread_reason]
    end

    tool :read_cost_invoice_file_again, Blob, :read_again do
      annotations title: "Read a cost invoice file again",
                  read_only_hint: false,
                  destructive_hint: false,
                  open_world_hint: true

      description "Read a file from list_unread_cost_invoice_files once more, when the user asks. Firmowid reads it in the " <>
                    "background, usually within a minute: it then becomes a cost invoice, or comes back to that list. " <>
                    "Reading files counts toward the plan's monthly document limit. Requires an accountant or administrator."

      select [:id, :original_filename, :processing_state]
    end
  end

  resources do
    resource Blob do
      define :list_blobs, action: :list
      define :list_ocr_documents, action: :ocr_documents
      define :get_blob, action: :read, get_by: [:id]

      define :create_blob, args: [:upload_path, :content_type, :original_filename]

      define :create_blob_for_processing,
        action: :create_blob,
        args: [
          :upload_path,
          :content_type,
          :original_filename,
          :processing_target,
          :processing_metadata
        ]

      define :destroy_blob, action: :destroy

      define :list_unread_cost_files, action: :list_unread_cost_files
      define :get_unread_cost_file, action: :list_unread_cost_files, get_by: [:id]
      define :read_cost_file_again, action: :read_again
      define :discard_unread_cost_file, action: :discard_unread_cost_file
    end
  end

  authorization do
    authorize :by_default
    require_actor? true
  end

  @doc """
  Finds an existing blob by checksum within the given scope, along with its linked CostInvoice (if any).

  Used by the KSeF flow, whose XML is stored as it came, to resolve duplicate blob conflicts.
  The query is scoped to the organization via the scope's tenant.
  """
  @spec find_blob_with_cost_invoice(String.t(), keyword()) ::
          {:ok, Blob.t(), CostInvoice.t() | nil} | {:error, :not_found}
  def find_blob_with_cost_invoice(checksum, opts) do
    with {:ok, blob} <- Blob |> Ash.Query.filter(blob_checksum == ^checksum) |> read_blob(opts) do
      {:ok, blob, linked_cost_invoice(blob, opts)}
    end
  end

  @doc """
  Finds the stored file an upload repeats, by the checksums `UploadFingerprint` gives
  for the upload.

  Used to safely reuse an existing organization-scoped blob instead of failing
  on duplicate uploads.
  """
  @spec find_same_file(UploadFingerprint.checksums(), keyword()) ::
          {:ok, Blob.t()} | {:error, :not_found}
  def find_same_file(checksums, opts) do
    # Two blobs can match when the graphics library changed between them: one holds the
    # file that was sent, the other only the same stored bytes.
    checksums
    |> same_file_query()
    |> Ash.Query.sort([
      {Ash.Expr.calc(source_checksum == ^checksums.source_checksum, type: :boolean), :desc_nils_last}
    ])
    |> Ash.Query.limit(1)
    |> read_blob(opts)
  end

  @doc """
  Whether the organization already holds the file, whoever may read it.
  """
  @spec same_file_stored?(UploadFingerprint.checksums(), keyword()) :: boolean()
  def same_file_stored?(checksums, opts) do
    checksums |> same_file_query() |> Ash.exists?(Keyword.put(opts, :authorize?, false))
  end

  defp same_file_query(%{blob_checksum: blob_checksum, source_checksum: source_checksum}) do
    Ash.Query.filter(
      Blob,
      source_checksum == ^source_checksum or blob_checksum == ^blob_checksum
    )
  end

  defp read_blob(query, opts) do
    case query |> Ash.Query.for_read(:read, %{}, opts) |> Ash.read_one(opts) do
      {:ok, %Blob{} = blob} -> {:ok, blob}
      _ -> {:error, :not_found}
    end
  end

  defp linked_cost_invoice(blob, opts) do
    case Invoicing.get_cost_invoice_by_blob_id(blob.id, opts) do
      {:ok, invoice} -> invoice
      {:error, _} -> nil
    end
  end

  @doc """
  Creates a blob or reuses an existing one that holds the same file.

  Makes uploads idempotent within an organization (avatars, leave attachments,
  etc.), including when the same file was uploaded previously.
  """
  @spec create_or_reuse_blob(String.t(), String.t(), String.t(), keyword()) ::
          {:ok, Blob.t()} | {:error, term()}
  def create_or_reuse_blob(path, content_type, original_filename, opts) do
    case create_blob(path, content_type, original_filename, opts) do
      {:ok, blob} ->
        {:ok, blob}

      {:error, %Invalid{} = error} ->
        if blob_checksum_conflict?(error) do
          checksums = UploadFingerprint.checksums(path, content_type, :none)

          case find_same_file(checksums, stored_file_opts(opts)) do
            {:ok, blob} -> {:ok, blob}
            {:error, :not_found} -> {:error, error}
          end
        else
          {:error, error}
        end

      {:error, error} ->
        {:error, error}
    end
  end

  # The uploader holds these bytes, so handing back the stored file reveals no
  # content, even when another member's record holds it; it does carry the name
  # the file was first uploaded under. The record the uploader attaches it to is
  # what lets them read it afterwards.
  defp stored_file_opts(opts) do
    tenant =
      case Keyword.fetch(opts, :scope) do
        {:ok, scope} -> Keyword.get(Ash.Scope.to_opts(scope), :tenant)
        :error -> Keyword.get(opts, :tenant)
      end

    [actor: %SystemActor{org_id: tenant, role: :document_blob_processor}, tenant: tenant]
  end

  @doc """
  Creates a cost-invoice blob or requeues processing for an existing failed one.

  Used by the manual upload flow where blobs are processed asynchronously via AshOban
  (OpenAI extraction). For KSeF invoices (already-parsed XML), use `create_blob/4`
  with `find_blob_with_cost_invoice/2` for duplicate recovery instead.

  Besides the Ash options, `opts` takes `:processing_metadata`, kept on a new
  or requeued blob until it is read: a `"transaction_id"` there links the invoice to that
  transaction when they match (`Firmowid.Invoicing.InvoiceMatching.match_cost_invoice_to_transaction/3`).
  `:replaces` is the id of a file that could not be read and that this one stands in for: the new
  file is read for the same transaction and the old one is deleted. It then has its own place among the
  files that could not be read if reading fails again.
  """
  @spec create_or_retry_cost_invoice_blob(String.t(), String.t(), String.t(), keyword()) ::
          {:ok, Blob.t()}
          | {:ok, :blob_reprocessing_started}
          | {:ok, :blob_already_processing}
          | {:ok, {:existing_cost_invoice, CostInvoice.t()}}
          | {:error, term()}
  def create_or_retry_cost_invoice_blob(path, content_type, original_filename, opts) do
    {replaced_id, opts} = Keyword.pop(opts, :replaces)

    read_opts = [scope: Keyword.fetch!(opts, :scope), not_found_error?: false]

    case replaced_id && get_unread_cost_file(replaced_id, read_opts) do
      {:ok, %Blob{} = replaced} ->
        replace_unread_cost_file(replaced, path, content_type, original_filename, opts)

      # Read again, replaced or deleted since the user saw it.
      gone when gone in [nil, {:ok, nil}] ->
        store_cost_invoice_file(path, content_type, original_filename, opts)

      {:error, error} ->
        {:error, error}
    end
  end

  defp replace_unread_cost_file(replaced, path, content_type, original_filename, opts) do
    kept = Map.take(replaced.processing_metadata, ["transaction_id"])
    opts = Keyword.update(opts, :processing_metadata, kept, &Map.merge(kept, &1))

    # The same file sent once more is read again, and stays.
    checksums = UploadFingerprint.checksums(path, content_type, :cost_invoice)

    same_file? =
      replaced.source_checksum == checksums.source_checksum or
        replaced.blob_checksum == checksums.blob_checksum

    with {:ok, result} <- store_cost_invoice_file(path, content_type, original_filename, opts),
         :ok <- if(same_file?, do: :ok, else: discard_replaced(replaced, opts)) do
      {:ok, result}
    end
  end

  defp discard_replaced(replaced, opts) do
    case discard_unread_cost_file(replaced, Keyword.take(opts, [:scope])) do
      # Read again or deleted while the new file was being stored, which is in Firmowid either way.
      {:error, %Invalid{errors: [%StaleRecord{}]}} -> :ok
      result -> result
    end
  end

  defp store_cost_invoice_file(path, content_type, original_filename, opts) do
    {processing_metadata, opts} = Keyword.pop(opts, :processing_metadata, %{})
    scope = Keyword.fetch!(opts, :scope)

    case create_blob_for_processing(
           path,
           content_type,
           original_filename,
           :cost_invoice,
           processing_metadata,
           opts
         ) do
      {:ok, blob} ->
        {:ok, blob}

      {:error, %Invalid{} = error} ->
        if blob_checksum_conflict?(error) do
          checksums = UploadFingerprint.checksums(path, content_type, :cost_invoice)
          handle_duplicate_cost_invoice_blob(checksums, processing_metadata, scope)
        else
          {:error, error}
        end

      {:error, error} ->
        {:error, error}
    end
  end

  defp handle_duplicate_cost_invoice_blob(checksums, processing_metadata, %Scope{} = scope) do
    opts = [scope: scope]

    case find_same_file(checksums, opts) do
      {:ok, blob} ->
        recover_duplicate_cost_invoice_blob(
          blob,
          linked_cost_invoice(blob, opts),
          processing_metadata,
          opts
        )

      {:error, :not_found} ->
        {:error, :blob_already_exists}
    end
  end

  defp recover_duplicate_cost_invoice_blob(
         %Blob{processing_target: :cost_invoice, processing_state: :failed} = blob,
         _cost_invoice,
         processing_metadata,
         opts
       ) do
    with {:ok, _pending_blob} <-
           blob
           |> Ash.Changeset.for_update(
             :mark_processing_pending,
             %{
               processing_metadata:
                 blob.processing_metadata
                 |> Map.take(["transaction_id"])
                 |> Map.merge(processing_metadata)
             },
             opts
           )
           |> Ash.update(opts) do
      {:ok, :blob_reprocessing_started}
    end
  end

  defp recover_duplicate_cost_invoice_blob(
         %Blob{processing_target: :cost_invoice, processing_state: state},
         cost_invoice,
         _processing_metadata,
         _opts
       )
       when state in [:pending, :processing] do
    if cost_invoice do
      {:ok, {:existing_cost_invoice, cost_invoice}}
    else
      {:ok, :blob_already_processing}
    end
  end

  defp recover_duplicate_cost_invoice_blob(_blob, %CostInvoice{} = cost_invoice, _processing_metadata, _opts) do
    {:ok, {:existing_cost_invoice, cost_invoice}}
  end

  defp recover_duplicate_cost_invoice_blob(_blob, nil, _processing_metadata, _opts) do
    {:error, :blob_already_exists}
  end

  # Every error must be the conflict: a duplicate whose S3 cleanup failed carries
  # the cleanup failure next to the checksum error, and `Enum.any?` would drop it
  # by treating the whole result as a plain duplicate.
  defp blob_checksum_conflict?(%Invalid{errors: errors}) do
    errors != [] and Enum.all?(errors, &blob_checksum_conflict_error?/1)
  end

  defp blob_checksum_conflict_error?(%InvalidAttribute{field: :blob_checksum}), do: true

  defp blob_checksum_conflict_error?(%InvalidChanges{fields: fields}) when is_list(fields), do: :blob_checksum in fields

  defp blob_checksum_conflict_error?(_), do: false

  @doc """
  Counts the documents the organization sent to OCR this month (Europe/Warsaw),
  which its plan limits. Takes the options of an Ash call: a `scope`, or an
  `actor` and a `tenant`.
  """
  @spec count_ocr_documents(keyword()) :: non_neg_integer()
  def count_ocr_documents(opts) do
    opts |> query_to_list_ocr_documents() |> Ash.count!(opts)
  end

  @doc """
  Whether an error of `create_blob` says the plan has no documents left this month.
  """
  @spec ocr_limit_error?(term()) :: boolean()
  def ocr_limit_error?(%Invalid{errors: errors}), do: Enum.any?(errors, &ocr_limit_error?/1)
  def ocr_limit_error?(%InvalidAttribute{field: :processing_target}), do: true
  def ocr_limit_error?(_error), do: false

  @doc """
  How many files of the target are still being read, or, with a `transaction_id`, how many of them an
  upload on that transaction's page sent.
  """
  @spec get_processing_blobs_count(atom(), Scope.t(), Ecto.UUID.t() | nil) ::
          non_neg_integer()
  def get_processing_blobs_count(processing_target, scope, transaction_id \\ nil) do
    processing_target
    |> Blob.query_to_list_processing(transaction_id, scope: scope)
    |> Ash.count!(scope: scope)
  end
end
