defmodule Firmowid.Invoicing.Services.KsefDocument do
  @moduledoc """
  The document KSeF holds for an invoice with a KSeF number, byte for byte. It is never rendered
  from the invoice's data, because the result could differ from what KSeF accepted.

  A cost invoice fetched from KSeF already has it as its file. Any other document is asked of
  KSeF once and kept in storage, since KSeF allows only 64 of these requests an hour.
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

  # An invoice with a KSeF number is never deleted, so its copy goes only with the organization's files.
  defp own_key(invoice), do: "#{invoice.organization_id}/#{invoice.id}-ksef.xml"

  defp fetch_from(invoice, object_key) do
    case S3Client.get_object(object_key) do
      {:ok, xml} -> {:ok, xml}
      {:error, {:http_status, 404}} -> download(invoice, object_key)
    end
  end

  defp download(invoice, object_key) do
    case Ksef.get_invoice_xml_by_ksef_number(invoice.ksef_number, invoice.organization_id) do
      {:ok, xml} ->
        # Plain text, as `Firmowid.Blobs.Changes.UploadToS3` stores XML: a browser runs scripts in XML.
        %Req.Response{status: 200} =
          S3Client.upload_binary!(xml, object_key, content_type: "text/plain")

        {:ok, xml}

      {:error, reason} ->
        failure = failure(reason)

        if failure == :refused,
          do: FailureReporter.report(reason, :ksef_document, invoice.organization_id, invoice.id)

        {:error, failure}
    end
  end

  defp failure(reason) when reason in [:not_connected, :unauthorized], do: :not_connected
  defp failure(reason) when reason in [:forbidden, :rate_limited], do: reason
  # The session is being renewed in the background.
  defp failure(:refresh_token_expired), do: :unavailable
  defp failure({:unexpected_response, status, _body}) when status >= 500, do: :unavailable
  defp failure(%module{}) when module in [Req.TransportError, Req.HTTPError], do: :unavailable
  defp failure(_reason), do: :refused
end
