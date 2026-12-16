defmodule Firmowid.Invoicing.Workers.BackfillMisreadCostInvoiceIdentifiersWorker do
  @moduledoc """
  One-off check of the seller's account and NIP on cost invoices read from documents before the
  reading verified them. A value failing its check is read again from the stored file
  (`ProcessCostInvoiceBlob.verify_identifiers/3`): a second reading that passes replaces it, one
  that fails too clears it.

  Enqueued by the `BackfillMisreadCostInvoiceIdentifiers` migration, because the file lives in S3,
  which a migration cannot read. Remove this worker once the job has run in production.
  """

  use Oban.Worker, queue: :cost_invoices, max_attempts: 3

  alias Firmowid.Blobs.Changes.ProcessDocumentBlob
  alias Firmowid.Blobs.Utils.ProcessCostInvoiceBlob
  alias Firmowid.Repo

  require Logger

  @impl Oban.Worker
  @spec perform(Oban.Job.t()) :: Oban.Worker.result()
  def perform(%Oban.Job{}) do
    # Without KSeF identifiers the invoice was read from a document (CostInvoice.invoice_source).
    %{rows: rows} =
      Repo.query!(
        """
        SELECT ci.id, ci.account_number, ci.seller_nip, o.nip, b.blob_path, b.original_filename
        FROM cost_invoices ci
        JOIN blobs b ON b.id = ci.blob_id
        JOIN organizations o ON o.id = ci.organization_id
        WHERE ci.ksef_number IS NULL
          AND ci.ksef_downloaded_at IS NULL
          AND ci.ksef_permanent_storage_date IS NULL
          AND (ci.account_number IS NOT NULL OR ci.seller_nip IS NOT NULL)
        """,
        [],
        skip_organization_id: true
      )

    misread =
      Enum.filter(rows, fn [_id, account_number, seller_nip, own_nip | _blob] ->
        ProcessCostInvoiceBlob.misread_fields(identifiers(account_number, seller_nip), own_nip) !=
          []
      end)

    counts = Enum.reduce(misread, %{corrected: 0, cleared: 0, missing: 0}, &verify_invoice/2)

    Logger.info(
      "Backfilled misread cost invoice identifiers: checked=#{length(rows)} misread=#{length(misread)} " <>
        "corrected=#{counts.corrected} cleared=#{counts.cleared} missing=#{counts.missing}"
    )

    :ok
  end

  # A corrected or cleared value passes the check, so a retry sees only the invoices left
  # unverified. A failure other than a missing file fails the job.
  defp verify_invoice([id, account_number, seller_nip, own_nip, blob_path, original_filename], counts) do
    metadata = identifiers(account_number, seller_nip)

    case ProcessDocumentBlob.load_document(%{
           blob_path: blob_path,
           original_filename: original_filename
         }) do
      {:ok, document} ->
        case ProcessCostInvoiceBlob.verify_identifiers(metadata, document, own_nip) do
          {:ok, verified} ->
            update_identifiers(id, verified)
            count_outcome(counts, metadata, verified)

          {:error, reason} ->
            raise "Cannot read the cost invoice identifiers again: #{inspect(reason)}"
        end

      # A file S3 no longer holds gives no second reading, so the misread values are cleared.
      {:error, {:http_status, 404}} ->
        verified = Map.drop(metadata, ProcessCostInvoiceBlob.misread_fields(metadata, own_nip))
        update_identifiers(id, verified)

        counts
        |> Map.update!(:missing, &(&1 + 1))
        |> count_outcome(metadata, verified)

      {:error, reason} ->
        raise "Cannot read the cost invoice document #{blob_path}: #{inspect(reason)}"
    end
  end

  # The invoice was bound on creation to the counterparty its NIP named; one bound by the NIP
  # that is replaced or cleared now, such as the organization's own, is unbound. A counterparty
  # linked by hand has another NIP and stays. SET expressions read the row before the update.
  defp update_identifiers(id, verified) do
    Repo.query!(
      """
      UPDATE cost_invoices ci
      SET account_number = $2,
          seller_nip = $3,
          counterparty_id = CASE
            WHEN ci.seller_nip IS DISTINCT FROM $3 AND EXISTS (
              SELECT 1 FROM counterparties cp
              WHERE cp.id = ci.counterparty_id
                AND regexp_replace(cp.tax_id, '\\D', '', 'g') = regexp_replace(ci.seller_nip, '\\D', '', 'g')
            ) THEN NULL
            ELSE ci.counterparty_id
          END
      WHERE ci.id = $1
      """,
      [id, verified["account_number"], verified["seller_nip"]],
      skip_organization_id: true
    )
  end

  # The fields whose value changed: a second reading replaced it or nothing replaced it.
  defp count_outcome(counts, metadata, verified) do
    Enum.reduce(["account_number", "seller_nip"], counts, fn key, counts ->
      cond do
        metadata[key] == verified[key] -> counts
        is_nil(verified[key]) -> Map.update!(counts, :cleared, &(&1 + 1))
        true -> Map.update!(counts, :corrected, &(&1 + 1))
      end
    end)
  end

  defp identifiers(account_number, seller_nip), do: %{"account_number" => account_number, "seller_nip" => seller_nip}
end
