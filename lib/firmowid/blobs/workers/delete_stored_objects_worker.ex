defmodule Firmowid.Blobs.Workers.DeleteStoredObjectsWorker do
  @moduledoc """
  Deletes the storage objects of a deleted blob (see `Firmowid.Blobs.Changes.DeleteFromS3`).

  Deleting a key that is already gone succeeds, so a retry repeats every key.
  """

  use Oban.Worker, queue: :document_blobs, max_attempts: 5

  alias Firmowid.S3Client

  # The previous release runs jobs beside the new one during a deploy, and would use up the
  # attempts of a worker it does not know.
  @delay_seconds 300

  @doc "Queues the deletion in the caller's transaction, so a rollback leaves the objects in place."
  @spec enqueue!([S3Client.object_key()], Ash.UUID.t()) :: Oban.Job.t()
  def enqueue!(object_keys, organization_id) do
    %{object_keys: object_keys}
    |> new(schedule_in: @delay_seconds)
    |> Firmowid.Oban.insert!(organization_id: organization_id)
  end

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{args: %{"object_keys" => object_keys}}) do
    Enum.reduce_while(object_keys, :ok, fn object_key, :ok ->
      case S3Client.delete_object(object_key) do
        # S3 answers 204 also for a key that is already gone; a 404 means the bucket is missing.
        {:ok, %Req.Response{status: status}} when status in 200..299 ->
          {:cont, :ok}

        # Req returns a refusal such as 403 as a response, not an error.
        {:ok, %Req.Response{status: status}} ->
          {:halt, {:error, {:http_status, status}}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
  end
end
