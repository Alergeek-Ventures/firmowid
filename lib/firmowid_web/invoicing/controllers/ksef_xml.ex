defmodule FirmowidWeb.Invoicing.Controllers.KsefXml do
  @moduledoc """
  Downloads the documents KSeF holds for a sales or a cost invoice, under the same access as the
  invoice's PDF: the invoice itself and the UPO of a sales invoice sent from Firmowid.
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

  def sales_invoice(conn, %{"id" => id}), do: send_invoice(conn, SalesInvoice.by_id(id, scope: conn.assigns.ash_scope))

  def cost_invoice(conn, %{"id" => id}), do: send_invoice(conn, CostInvoice.by_id(id, scope: conn.assigns.ash_scope))

  def upo(conn, %{"id" => id}) do
    case SalesInvoice.by_id(id, scope: conn.assigns.ash_scope) do
      {:ok, %{ksef_number: ksef_number, ksef_session_reference_number: session} = invoice}
      when is_binary(ksef_number) and is_binary(session) ->
        send_xml(conn, KsefDocument.fetch_upo(invoice), "UPO-#{ksef_number}.xml")

      _unknown_or_sent_elsewhere ->
        send_resp(conn, 404, "Not found")
    end
  end

  defp send_invoice(conn, {:ok, %{ksef_number: ksef_number} = invoice}) when is_binary(ksef_number) do
    send_xml(
      conn,
      KsefDocument.fetch(invoice, scope: conn.assigns.ash_scope),
      ksef_number <> ".xml"
    )
  end

  defp send_invoice(conn, _unknown_or_without_number), do: send_resp(conn, 404, "Not found")

  defp send_xml(conn, {:ok, xml}, filename) do
    send_download(conn, {:binary, xml}, filename: filename, content_type: "application/xml")
  end

  defp send_xml(conn, {:error, failure}, _filename) do
    send_resp(conn, Map.fetch!(@statuses, failure), "No document")
  end
end
