defmodule Firmowid.Ksef.Workers.BackfillCostInvoiceSaleDateWorker do
  @moduledoc """
  One-off re-derivation of the sale date of KSeF cost invoices imported before the parser read it
  from the whole document: the XML lives in S3, which a migration cannot read, so this job
  re-parses each stored invoice and keeps the sale date its document states.

  Enqueued by the `BackfillKsefCostInvoiceSaleDate` migration. Remove this worker once the job
  has run in production. A user cannot edit a cost invoice's sale date, so a retry sees only the
  rows whose sale date still equals their issue date.
  """

  use Oban.Worker, queue: :cost_invoices, max_attempts: 3

  alias Firmowid.Ksef.Services.InvoiceParser
  alias Firmowid.Repo
  alias Firmowid.S3Client
  alias Firmowid.Taxes.Forecast.Recalculation

  require Logger

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{}) do
    # Only such a row still holds the value the import gave it, the issue date.
    %{rows: rows} =
      Repo.query!(
        """
        SELECT ci.id, b.blob_path
        FROM cost_invoices ci
        JOIN blobs b ON b.id = ci.blob_id
        WHERE ci.ksef_number IS NOT NULL
          AND ci.sale_date = ci.issue_date
        """,
        [],
        skip_organization_id: true
      )

    counts = Enum.reduce(rows, %{changed: 0, unreadable: 0, missing: 0}, &backfill/2)

    Logger.info(
      "Backfilled KSeF cost invoice sale dates: checked=#{length(rows)} changed=#{counts.changed} " <>
        "unreadable=#{counts.unreadable} missing=#{counts.missing}"
    )

    :ok
  end

  # An XML the parser cannot read, or one S3 no longer holds, keeps its sale date, so a retry sees
  # only the rows left unchanged. Any other S3 failure fails the job, which then retries them.
  defp backfill([id, blob_path], counts) do
    case S3Client.get_object(blob_path) do
      {:ok, xml} -> backfill_from_xml(id, xml, counts)
      {:error, {:http_status, 404}} -> Map.update!(counts, :missing, &(&1 + 1))
      {:error, reason} -> raise "Cannot read the KSeF XML #{blob_path}: #{inspect(reason)}"
    end
  end

  defp backfill_from_xml(id, xml, counts) do
    case InvoiceParser.parse(xml) do
      {:ok, %{sale_date: sale_date, issue_date: issue_date}} when sale_date != issue_date ->
        """
        UPDATE cost_invoices SET sale_date = $2
        WHERE id = $1 AND sale_date = issue_date
        RETURNING organization_id::text
        """
        |> Repo.query!([id, sale_date], skip_organization_id: true)
        |> case do
          # The raw UPDATE bypasses the resource's `RecalculateForecasts` change, so the VAT and PIT
          # forecasts, which read the sale date, are queued here, at once, for a later failure to
          # keep. The organization's waiting recalculation absorbs the repeats.
          %{rows: [[organization_id]]} ->
            Recalculation.later(organization_id)
            Map.update!(counts, :changed, &(&1 + 1))

          # Deleted since the select.
          %{rows: []} ->
            counts
        end

      {:ok, _attrs} ->
        counts

      {:error, _reason} ->
        Map.update!(counts, :unreadable, &(&1 + 1))
    end
  end
end
