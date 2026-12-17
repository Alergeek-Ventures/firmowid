defmodule Firmowid.Delegations.Changes.CreateSignedSettlementBlob do
  @moduledoc "Stores the employee-signed settlement PDF and relates it to the delegation."

  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  alias Firmowid.Blobs

  @max_file_size 10 * 1024 * 1024

  # Runs outside the action transaction, like CreateSignedCommandBlob: a checksum conflict
  # inside the transaction would abort it before create_or_reuse_blob could reuse the blob.
  # A rejected file, such as one with a broken signature, must not be stored. Ash's
  # bulk update ignores only_when_valid? on changes without a where condition.
  @impl true
  def change(%{valid?: false} = changeset, _opts, _context), do: changeset

  def change(changeset, _opts, context) do
    with upload_path when is_binary(upload_path) <-
           Ash.Changeset.get_argument(changeset, :upload_path),
         :ok <- validate_size(upload_path),
         content_type when is_binary(content_type) <-
           Ash.Changeset.get_argument(changeset, :content_type),
         filename when is_binary(filename) <-
           Ash.Changeset.get_argument(changeset, :original_filename),
         {:ok, blob} <-
           Blobs.create_or_reuse_blob(upload_path, content_type, filename,
             actor: context.actor,
             tenant: context.tenant
           ) do
      Ash.Changeset.force_change_attribute(changeset, :signed_settlement_blob_id, blob.id)
    else
      nil ->
        Ash.Changeset.add_error(changeset,
          field: :upload_path,
          message: gettext_noop("Choose the signed PDF file.")
        )

      {:error, error} ->
        Ash.Changeset.add_error(changeset, error)
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  # upload_path is allocated by Phoenix LiveView in its configured temporary upload directory.
  defp validate_size(upload_path) do
    case File.stat(upload_path) do
      {:ok, %{size: size}} when size <= @max_file_size -> :ok
      {:ok, _stat} -> {:error, gettext_noop("The file is too large (max 10 MB).")}
      {:error, reason} -> {:error, reason}
    end
  end
end
