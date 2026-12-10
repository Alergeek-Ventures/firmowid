defmodule Firmowid.Ksef.Workers.BackfillCostInvoiceSwiftWorker do
  @moduledoc """
  One-off fill of the bank SWIFT code of KSeF cost invoices imported before the parser read it.
  The job re-parses each stored invoice XML and keeps the SWIFT code its bank account states.

  Enqueued by the `BackfillKsefCostInvoiceSwift` migration and again by
  `RequeueKsefCostInvoiceSwiftBackfill`, because the XML lives in S3, which a migration cannot
  read. Remove this worker once the job has run in production.
  """

  use Oban.Worker, queue: :cost_invoices, max_attempts: 3

  alias Firmowid.Ksef.Services.InvoiceParser
  alias Firmowid.Repo
  alias Firmowid.S3Client

  require Logger

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{}) do
    # SWIFT sits next to the account number (RachunekBankowy), so an invoice without one has none.
    %{rows: rows} =
      Repo.query!(
        """
        SELECT ci.id, b.blob_path
        FROM cost_invoices ci
        JOIN blobs b ON b.id = ci.blob_id
        WHERE ci.ksef_number IS NOT NULL
          AND ci.account_number IS NOT NULL
          AND ci.account_swift IS NULL
        """,
        [],
        skip_organization_id: true
      )

    counts = Enum.reduce(rows, %{filled: 0, unreadable: 0, missing: 0}, &fill_account_swift/2)

    Logger.info(
      "Backfilled KSeF cost invoice SWIFT: checked=#{length(rows)} filled=#{counts.filled} " <>
        "unreadable=#{counts.unreadable} missing=#{counts.missing}"
    )

    :ok
  end

  # An XML the parser cannot read, or one S3 no longer holds, keeps its NULL SWIFT, so a retry sees
  # only the rows left unfilled. Any other S3 failure fails the job, which then retries those rows.
  defp fill_account_swift([id, blob_path], counts) do
    case S3Client.get_object(blob_path) do
      {:ok, xml} -> fill_from_xml(id, xml, counts)
      {:error, {:http_status, 404}} -> Map.update!(counts, :missing, &(&1 + 1))
      {:error, reason} -> raise "Cannot read the KSeF XML #{blob_path}: #{inspect(reason)}"
    end
  end

  defp fill_from_xml(id, xml, counts) do
    case InvoiceParser.parse(xml) do
      {:ok, %{account_swift: nil}} ->
        counts

      {:ok, %{account_swift: account_swift}} ->
        %{num_rows: num_rows} =
          Repo.query!(
            "UPDATE cost_invoices SET account_swift = $2 WHERE id = $1 AND account_swift IS NULL",
            [id, account_swift],
            skip_organization_id: true
          )

        Map.update!(counts, :filled, &(&1 + num_rows))

      {:error, _reason} ->
        Map.update!(counts, :unreadable, &(&1 + 1))
    end
  end
end
