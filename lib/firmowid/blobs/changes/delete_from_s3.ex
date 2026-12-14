defmodule Firmowid.Blobs.Changes.DeleteFromS3 do
  @moduledoc """
  Deletes the S3 object associated with a blob, and a picture's small copies
  (`Firmowid.Blobs.PictureVariants`), after the DB record is destroyed.

  Runs as an `after_action` hook on the destroy action. If S3 deletion fails,
  the failure is reported (`Degradation`) but the destroy still succeeds — an
  orphaned S3 object is cheaper than an orphaned DB record, and S3 lifecycle
  policies can clean up stale objects.
  """
  use Ash.Resource.Change

  alias Firmowid.Blobs.PictureVariants
  alias Firmowid.Degradation
  alias Firmowid.S3Client

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, record ->
      # One report per blob: its copies fail for the same reason as the original.
      case record |> object_keys() |> Enum.map(&delete_object/1) |> Enum.find(&(&1 != :ok)) do
        nil -> :ok
        {:error, reason} -> Degradation.report(reason, :s3_blob_delete)
      end

      {:ok, record}
    end)
  end

  # Copies may exist without a placeholder (an upload that failed halfway); deleting a
  # missing key is harmless, so every blob tries them.
  defp object_keys(record),
    do: [to_string(record.blob_path) | Enum.map(PictureVariants.widths(), &PictureVariants.object_key(record, &1))]

  # Req returns a refusal such as 403 as a response, not an error.
  defp delete_object(key) do
    case S3Client.delete_object(key) do
      {:ok, %Req.Response{status: status}} when status in 200..299 -> :ok
      {:ok, %Req.Response{status: status}} -> {:error, {:http_status, status}}
      {:error, _reason} = error -> error
    end
  end
end
