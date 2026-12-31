defmodule FirmowidWeb.Invoicing.Controllers.KsefXml do
  @moduledoc """
  Downloads the document KSeF holds for a sales or a cost invoice, under the same access as the
  invoice's PDF.
  """
  use FirmowidWeb, :controller

  alias Firmowid.Invoicing.CostInvoice
  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.KsefDocument

  # `Components.InvoiceDownloadModal` words these statuses for the user.
  @statuses %{
    not_connected: 409,
    forbidden: 403,
    rate_limited: 429,
    unavailable: 503,
    refused: 502
  }

  def sales_invoice(conn, %{"id" => id}), do: send_xml(conn, SalesInvoice.by_id(id, scope: conn.assigns.ash_scope))

  def cost_invoice(conn, %{"id" => id}), do: send_xml(conn, CostInvoice.by_id(id, scope: conn.assigns.ash_scope))

  defp send_xml(conn, {:ok, %{ksef_number: ksef_number} = invoice}) when is_binary(ksef_number) do
    case KsefDocument.fetch(invoice, scope: conn.assigns.ash_scope) do
      {:ok, xml} ->
        send_download(conn, {:binary, xml},
          filename: ksef_number <> ".xml",
          content_type: "application/xml"
        )

      {:error, failure} ->
        send_resp(conn, Map.fetch!(@statuses, failure), "No document")
    end
  end

  defp send_xml(conn, _unknown_or_without_number), do: send_resp(conn, 404, "Not found")
end
