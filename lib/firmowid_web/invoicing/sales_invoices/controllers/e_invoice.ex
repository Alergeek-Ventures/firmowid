defmodule FirmowidWeb.Invoicing.SalesInvoices.Controllers.EInvoice do
  @moduledoc """
  Downloads a sales invoice as a file in the European e-invoice standard, for the client's
  accounting program.
  """
  use FirmowidWeb, :controller

  alias Firmowid.Invoicing.SalesInvoice
  alias Firmowid.Invoicing.Services.InvoiceUbl

  @doc "Sends the file, 404 for an unknown invoice, or 422 for one the format does not cover."
  @spec download(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def download(conn, %{"id" => id}) do
    opts = [scope: conn.assigns.ash_scope]

    case SalesInvoice.by_id(id, opts) do
      {:ok, invoice} -> send_e_invoice(conn, invoice, InvoiceUbl.render(invoice, opts))
      {:error, _not_found} -> send_resp(conn, 404, "Not found")
    end
  end

  defp send_e_invoice(conn, invoice, {:ok, xml}) do
    send_download(conn, {:binary, xml},
      filename: invoice.invoice_number <> ".xml",
      content_type: "application/xml"
    )
  end

  # The download window says why such an invoice has no file and offers none.
  defp send_e_invoice(conn, _invoice, {:error, _reason}), do: send_resp(conn, 422, "No e-invoice")
end
