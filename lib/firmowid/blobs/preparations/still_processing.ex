defmodule Firmowid.Blobs.Preparations.StillProcessing do
  @moduledoc """
  Narrows a blob query to the files of the `processing_target` argument that are still waiting to be
  read or being read, and, with a `transaction_id` argument, to those sent by an upload on that
  transaction's page. (A module of its own: `Blob` is at the resource size limit.)
  """
  use Ash.Resource.Preparation

  require Ash.Query

  @impl true
  def prepare(query, _opts, _context) do
    target = Ash.Query.get_argument(query, :processing_target)

    query =
      Ash.Query.filter(
        query,
        processing_target == ^target and processing_state in [:pending, :processing]
      )

    case Ash.Query.get_argument(query, :transaction_id) do
      nil ->
        query

      transaction_id ->
        Ash.Query.filter(
          query,
          fragment("?->>'transaction_id' = ?::text", processing_metadata, ^transaction_id)
        )
    end
  end
end
