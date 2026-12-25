defmodule FirmowidWeb.Guest.Controllers.EInvoice do
  @moduledoc "Shows an e-invoice from its KSeF XML file as a PDF, to anyone. The file is not kept."
  use FirmowidWeb, :controller

  alias Firmowid.Invoicing.Services.CostInvoiceBasePdf
  alias Firmowid.Ksef.Services.InvoiceParser
  alias FirmowidWeb.Guest.Components.Pages
  alias FirmowidWeb.Guest.Utilities.Limiter

  # Over a thousand lines and a few seconds to render. KSeF takes up to 1 MB, but a file that big
  # takes most of a minute, too long for a page open to anyone.
  @max_xml_bytes 300_000

  # The time grows with the square of the lines, and a small file can hold thousands of empty ones.
  @max_seconds 10

  plug :put_view, html: Pages
  plug :put_root_layout, html: false

  @doc "The page where one picks the XML file."
  def show(conn, _params), do: render(conn, :e_invoice, layout: false, error: nil)

  # sobelow_skip ["XSS.SendResp", "Traversal.FileModule"]
  # The body is a generated PDF binary; the path is Plug's own temporary file of the upload.
  @doc "The PDF of the sent file."
  def pdf(conn, %{"plik" => %Plug.Upload{path: path}}) do
    with {:ok, %{size: size}} when size <= @max_xml_bytes <- File.stat(path),
         {:ok, xml} <- File.read(path),
         {:ok, number} <- InvoiceParser.invoice_number(xml),
         true <- Limiter.allow_pdf?(conn),
         {:ok, pdf} <- CostInvoiceBasePdf.Ksef.render(xml, @max_seconds) do
      send_download(conn, {:binary, pdf},
        filename: number <> ".pdf",
        content_type: "application/pdf",
        disposition: :inline
      )
    else
      false ->
        refuse(conn, 429, Pages.too_many_pdfs())

      {:error, :xslt_timeout} ->
        refuse(conn, 422, Pages.too_many_lines())

      {:ok, %File.Stat{}} ->
        refuse(conn, 422, Pages.not_an_e_invoice())

      :error ->
        refuse(conn, 422, Pages.not_an_e_invoice())

      {:error, :doctype_not_allowed} ->
        refuse(conn, 422, Pages.not_an_e_invoice())

      {:error, {:invalid_xml, _location, _reason}} ->
        refuse(conn, 422, Pages.not_an_e_invoice())

      # The statuses xsltproc itself gives; a missing or killed program is not the file's fault.
      {:error, {:xsltproc_failed, status, _output}} when status in 1..11 ->
        refuse(conn, 422, Pages.not_an_e_invoice())
    end
  end

  def pdf(conn, _params), do: refuse(conn, 422, Pages.not_an_e_invoice())

  # A browser gets the page again; a program, such as an assistant's curl, only the reason.
  defp refuse(conn, status, error) do
    conn = put_status(conn, status)

    if conn |> get_req_header("accept") |> Enum.any?(&String.contains?(&1, "text/html")),
      do: conn |> put_format(:html) |> render(:e_invoice, layout: false, error: error),
      else: text(conn, error)
  end
end
