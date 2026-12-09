defmodule Firmowid.Ksef.Workers.BackfillCostInvoiceSwiftWorker do
  @moduledoc """
  One-off fill of the bank SWIFT code of KSeF cost invoices imported before the parser read it.
  The job re-parses each stored invoice XML and keeps the SWIFT code its bank account states.

  Enqueued by the `BackfillKsefCostInvoiceSwift` migration, because the XML lives in S3, which a
  migration cannot read. Remove this worker once the job has run in production.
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

    {filled, unreadable} = Enum.reduce(rows, {0, 0}, &fill_account_swift/2)

    Logger.info("Backfilled KSeF cost invoice SWIFT: checked=#{length(rows)} filled=#{filled} unreadable=#{unreadable}")

    :ok
  end

  # An XML the parser cannot read keeps its NULL SWIFT, so a retry sees only the rows left unfilled.
  # A document S3 does not return fails the job, which then retries the rows still unfilled.
  defp fill_account_swift([id, blob_path], {filled, unreadable}) do
    {:ok, url} = S3Client.presigned_get_url(blob_path)
    %{status: 200, body: xml} = Req.get!(url)

    case InvoiceParser.parse(xml) do
      {:ok, %{account_swift: nil}} ->
        {filled, unreadable}

      {:ok, %{account_swift: account_swift}} ->
        %{num_rows: num_rows} =
          Repo.query!(
            "UPDATE cost_invoices SET account_swift = $2 WHERE id = $1 AND account_swift IS NULL",
            [id, account_swift],
            skip_organization_id: true
          )

        {filled + num_rows, unreadable}

      {:error, _reason} ->
        {filled, unreadable + 1}
    end
  end
end
