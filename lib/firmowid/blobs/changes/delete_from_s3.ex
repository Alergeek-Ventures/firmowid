defmodule Firmowid.Blobs.Changes.DeleteFromS3 do
  @moduledoc """
  Deletes the S3 object of a deleted blob, and a picture's small copies
  (`Firmowid.Blobs.PictureVariants`).

  A blob is often deleted inside a larger transaction, such as its invoice's deletion, which can
  still roll back after this action. So the deletion is a job queued in that transaction: it exists
  only once the whole transaction commits, and a row is never left without its file.
  """
  use Ash.Resource.Change

  alias Firmowid.Blobs.PictureVariants
  alias Firmowid.Blobs.Workers.DeleteStoredObjectsWorker

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, record ->
      record |> object_keys() |> DeleteStoredObjectsWorker.enqueue!(record.organization_id)
      {:ok, record}
    end)
  end

  # Copies may exist without a placeholder (an upload that failed halfway); deleting a
  # missing key is harmless, so every blob tries them.
  defp object_keys(record),
    do: [to_string(record.blob_path) | Enum.map(PictureVariants.widths(), &PictureVariants.object_key(record, &1))]
end
