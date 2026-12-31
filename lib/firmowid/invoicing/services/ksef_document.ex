defmodule Firmowid.Invoicing.Services.KsefDocument do
  @moduledoc """
  The documents KSeF holds for an invoice with a KSeF number, byte for byte: the invoice itself and,
  for one sent from Firmowid, its UPO (the official confirmation that KSeF accepted it). They are
  never rendered from the invoice's data, because the result could differ from what KSeF holds.

  A cost invoice fetched from KSeF already has its document as its file. Any other document is asked
  of KSeF once and kept in storage, since KSeF limits these requests, for invoices to 64 an hour.
  """

  alias Firmowid.Blobs.Blob
  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.FailureReporter
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Ksef
  alias Firmowid.S3Client

  @type failure :: :not_connected | :forbidden | :rate_limited | :unavailable | :refused

  @doc """
  Returns the XML of an invoice the caller has already read with their own access.

  Without a working connection it is `:not_connected`, and `:forbidden` when the connection may not
  view invoices. `:refused` is any answer that waiting will not change; it is reported to Sentry.
  """
  @spec fetch(SalesInvoice.t() | CostInvoice.t(), keyword()) ::
          {:ok, binary()} | {:error, failure()}
  def fetch(%CostInvoice{} = invoice, opts) do
    case Ash.load!(invoice, :blob, opts) do
      %{blob: %Blob{blob_path: path}} ->
        fetch_from(invoice, if(Path.extname(path) == ".xml", do: path, else: own_key(invoice)))

      %{blob: nil} ->
        fetch_from(invoice, own_key(invoice))
    end
  end

  def fetch(%SalesInvoice{} = invoice, _opts), do: fetch_from(invoice, own_key(invoice))

  @doc """
  Returns the UPO of a sales invoice the caller has already read with their own access.

  KSeF gives it only by the session the invoice was sent in, which Firmowid knows only for an
  invoice it sent itself. The failures are those of `fetch/2`, except that `:forbidden` means a
  connection that may not issue invoices.
  """
  @spec fetch_upo(SalesInvoice.t()) :: {:ok, binary()} | {:error, failure()}
  def fetch_upo(%SalesInvoice{ksef_session_reference_number: session_reference} = invoice)
      when is_binary(session_reference) do
    stored_or_downloaded(
      invoice,
      "#{invoice.organization_id}/#{invoice.id}-upo.xml",
      :ksef_upo,
      fn ->
        Ksef.get_invoice_upo(session_reference, invoice.ksef_number, invoice.organization_id)
      end
    )
  end

  # An invoice with a KSeF number is never deleted, so its copy goes only with the organization's files.
  defp own_key(invoice), do: "#{invoice.organization_id}/#{invoice.id}-ksef.xml"

  defp fetch_from(invoice, object_key) do
    stored_or_downloaded(invoice, object_key, :ksef_document, fn ->
      Ksef.get_invoice_xml_by_ksef_number(invoice.ksef_number, invoice.organization_id)
    end)
  end

  defp stored_or_downloaded(invoice, object_key, operation, download) do
    case S3Client.get_object(object_key) do
      {:ok, xml} -> {:ok, xml}
      {:error, {:http_status, 404}} -> store(download.(), invoice, object_key, operation)
    end
  end

  defp store({:ok, xml}, _invoice, object_key, _operation) do
    # Plain text, as `Firmowid.Blobs.Changes.UploadToS3` stores XML: a browser runs scripts in XML.
    %Req.Response{status: 200} =
      S3Client.upload_binary!(xml, object_key, content_type: "text/plain")

    {:ok, xml}
  end

  defp store({:error, reason}, invoice, _object_key, operation) do
    failure = failure(reason)

    if failure == :refused,
      do: FailureReporter.report(reason, operation, invoice.organization_id, invoice.id)

    {:error, failure}
  end

  defp failure(reason) when reason in [:not_connected, :unauthorized], do: :not_connected
  defp failure(reason) when reason in [:forbidden, :rate_limited], do: reason
  # The session is being renewed in the background.
  defp failure(:refresh_token_expired), do: :unavailable
  defp failure({:unexpected_response, status, _body}) when status >= 500, do: :unavailable
  defp failure(%module{}) when module in [Req.TransportError, Req.HTTPError], do: :unavailable
  defp failure(_reason), do: :refused
end
