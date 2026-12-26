defmodule Firmowid.Ksef.Workers.BackfillCostInvoiceSplitPaymentWorker do
  @moduledoc """
  One-off fill, from each stored invoice XML, of what the parser did not read from KSeF cost invoices
  imported before: the split payment mark (P_18A), what was paid before the invoice was issued, and
  the factor's account. Without them the list of what to pay would show an invoice already paid, or
  the seller's account in place of the factor's.

  It fills only what is empty. The account is the one exception: where the XML names a factor's
  account and it is not known yet whose the saved one is, the factor's replaces the seller's.

  Enqueued by the `BackfillKsefCostInvoiceSplitPayment` migration, because the XML lives in S3,
  which a migration cannot read. Remove this worker once the job has run in production.
  """

  use Oban.Worker, queue: :cost_invoices, max_attempts: 3

  alias Firmowid.Ksef.Services.InvoiceParser
  alias Firmowid.Repo
  alias Firmowid.S3Client

  require Logger

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{}) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT ci.id, b.blob_path
        FROM cost_invoices ci
        JOIN blobs b ON b.id = ci.blob_id
        WHERE ci.ksef_number IS NOT NULL
          AND (ci.split_payment IS NULL OR ci.paid_before_issue IS NULL)
        ORDER BY ci.issue_date DESC
        """,
        [],
        skip_organization_id: true
      )

    results = Enum.frequencies_by(rows, &fill/1)
    Logger.info("Backfilled KSeF cost invoice payment details: #{inspect(results)}")

    # The retry sees only the rows left.
    if results[:failed],
      do: {:error, "S3 did not return #{results[:failed]} KSeF XML files"},
      else: :ok
  end

  # An XML the parser cannot read, or one S3 no longer holds, keeps its NULL.
  defp fill([id, blob_path]) do
    case S3Client.get_object(blob_path) do
      {:ok, xml} ->
        fill_from_xml(id, xml)

      {:error, {:http_status, 404}} ->
        :missing

      {:error, reason} ->
        Logger.warning("Cannot read the KSeF XML #{blob_path}: #{inspect(reason)}")
        :failed
    end
  end

  defp fill_from_xml(id, xml) do
    case InvoiceParser.parse(xml) do
      {:ok, attrs} ->
        Repo.query!(
          """
          UPDATE cost_invoices
          SET split_payment = COALESCE(split_payment, $2),
              paid_before_issue = COALESCE(paid_before_issue, $3),
              account_number = CASE WHEN account_is_factors IS NULL AND $4 THEN $5 ELSE account_number END,
              account_swift = CASE WHEN account_is_factors IS NULL AND $4 THEN $6 ELSE account_swift END,
              account_is_factors = COALESCE(account_is_factors, $4)
          WHERE id = $1
          """,
          [
            id,
            attrs.split_payment,
            attrs.paid_before_issue,
            attrs.account_is_factors,
            attrs.account_number,
            attrs.account_swift
          ],
          skip_organization_id: true
        )

        :filled

      {:error, _reason} ->
        :unreadable
    end
  end
end
