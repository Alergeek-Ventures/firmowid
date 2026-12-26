defmodule Firmowid.Blobs.Workers.CheckStoredFilesWorker do
  @moduledoc """
  Asks the storage once a week whether the file of every blob is still there.

  A row without its file shows only when someone opens the document, so the job fails with the
  totals when any is missing, and the usual error reporting tells about it. The totals name no
  company or file. To find the files, compare `blobs.blob_path` with the storage.
  """

  # The next week's run is the retry: a second pass would only report the same files again.
  use Oban.Worker, queue: :document_blobs, max_attempts: 1

  alias Firmowid.Repo
  alias Firmowid.S3Client

  require Logger

  defmodule MissingFilesError do
    @moduledoc "Files that Firmowid has a row for and the storage does not hold, or did not answer about."
    defexception [:missing, :unanswered, :total]

    @impl true
    def message(%{missing: missing, unanswered: unanswered, total: total}),
      do: "Stored files: #{missing} missing, #{unanswered} without an answer, of #{total}"
  end

  @concurrency 4

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{}) do
    %{rows: rows} = Repo.query!("SELECT id, blob_path FROM blobs", [], skip_organization_id: true)

    answers =
      rows
      |> Task.async_stream(fn [id, blob_path] -> {id, S3Client.object_exists?(blob_path)} end,
        max_concurrency: @concurrency,
        ordered: false,
        timeout: to_timeout(minute: 2)
      )
      |> Enum.map(fn {:ok, answer} -> answer end)

    result = %MissingFilesError{
      missing: count_kept(for {id, {:ok, false}} <- answers, do: id),
      unanswered: Enum.count(answers, &match?({_id, {:error, _reason}}, &1)),
      total: length(rows)
    }

    if result.missing + result.unanswered > 0 do
      # Sentry blanks the texts of exceptions and keeps those of logs.
      Logger.error(Exception.message(result))
      raise result
    end

    :ok
  end

  # A blob deleted while the check ran is not missing its file.
  defp count_kept(ids) do
    %{rows: [[count]]} =
      Repo.query!("SELECT count(*) FROM blobs WHERE id = ANY($1)", [ids], skip_organization_id: true)

    count
  end
end
