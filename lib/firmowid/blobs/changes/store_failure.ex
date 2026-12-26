defmodule Firmowid.Blobs.Changes.StoreFailure do
  @moduledoc "Keeps why a file could not be read in its `processing_metadata`, for the person who sent it."
  use Ash.Resource.Change
  use Gettext, backend: Firmowid.Gettext

  @impl true
  def change(changeset, _opts, _context) do
    failure =
      Map.reject(
        %{
          error: Ash.Changeset.get_argument(changeset, :error) || "unknown_error",
          error_code: Ash.Changeset.get_argument(changeset, :error_code) || "processing_failed",
          error_message:
            Ash.Changeset.get_argument(changeset, :error_message) ||
              gettext_noop("Could not process the file."),
          cost_invoice_id: Ash.Changeset.get_argument(changeset, :cost_invoice_id),
          unreadable_fields: Ash.Changeset.get_argument(changeset, :unreadable_fields)
        },
        fn {_key, value} -> is_nil(value) end
      )

    # The transaction the file was sent for is kept for the next attempt.
    metadata =
      changeset.data.processing_metadata |> Map.take(["transaction_id"]) |> Map.merge(failure)

    Ash.Changeset.force_change_attribute(changeset, :processing_metadata, metadata)
  end
end
