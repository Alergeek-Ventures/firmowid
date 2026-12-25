defmodule FirmowidWeb.Development.Controllers.Guest do
  @moduledoc """
  Development-only pages behind `FirmowidMcp.Guest`: a pro forma carried by its link, with its PDF
  and saving it in an account, and an e-invoice shown from its XML file.
  """
  use FirmowidWeb, :controller

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ProFormaInvoice.Document
  alias Firmowid.Invoicing.Services.CostInvoiceBasePdf
  alias Firmowid.Invoicing.Services.SalesInvoiceBasePdf
  alias Firmowid.Invoicing.Types.GuestProForma
  alias Firmowid.Ksef.Services.InvoiceParser
  alias FirmowidWeb.Development.Components.GuestPages
  alias FirmowidWeb.Development.Utilities.GuestLinks
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  # KSeF takes invoices of up to 1 MB without attachments.
  @max_xml_bytes 1_000_000

  plug :put_view, html: GuestPages
  plug :put_root_layout, html: false
  plug :prevent_indexing

  plug :load_pro_forma
       when action in [:pro_forma, :pro_forma_pdf, :confirm_pro_forma, :save_pro_forma]

  @doc "The page of a pro forma, for anyone with its link."
  def pro_forma(conn, _params), do: render_pro_forma(conn, organization: nil)

  # sobelow_skip ["XSS.SendResp"]
  # The body is a generated PDF binary, served as an application/pdf attachment.
  @doc "The PDF of a pro forma."
  def pro_forma_pdf(conn, _params) do
    %{guest: guest, document: document} = conn.assigns

    {:ok, pdf} =
      SalesInvoiceBasePdf.render(document,
        show_vat: guest.seller_is_vat_payer,
        firmowid_branding: true
      )

    send_download(conn, {:binary, pdf},
      filename: guest.number <> ".pdf",
      content_type: "application/pdf"
    )
  end

  @doc "Asks the signed-in member whether to save the pro forma in their company."
  def confirm_pro_forma(conn, _params), do: render_pro_forma(conn, organization: conn.assigns.current_org)

  @doc "Saves the pro forma in the company whose NIP it states."
  def save_pro_forma(conn, _params) do
    %{guest: guest, document: document, current_org: organization, ash_scope: scope} =
      conn.assigns

    with true <- guest.seller_nip == organization.nip,
         {:ok, pro_forma} <-
           document |> Document.attributes() |> Invoicing.issue_pro_forma(scope: scope) do
      redirect(conn, to: Navigation.pro_forma_show_path(pro_forma))
    else
      false ->
        render_pro_forma(conn, organization: organization)

      {:error, _number_in_use_or_forbidden} ->
        render_pro_forma(conn,
          organization: organization,
          error: "Nie udało się zapisać. Pro forma o tym numerze może już być na koncie."
        )
    end
  end

  @doc "The page where one picks the XML file of an e-invoice."
  def e_invoice(conn, _params), do: render(conn, :e_invoice, layout: false, error: nil)

  # sobelow_skip ["XSS.SendResp", "Traversal.FileModule"]
  # The body is a generated PDF binary; the path is Plug's own temporary file of the upload.
  @doc "The PDF of the sent e-invoice. The file is not kept."
  def e_invoice_pdf(conn, %{"plik" => %Plug.Upload{path: path}}) do
    with {:ok, %{size: size}} when size <= @max_xml_bytes <- File.stat(path),
         {:ok, xml} <- File.read(path),
         {:ok, %{invoice_identifier: number}} when number != "" <- InvoiceParser.parse(xml),
         {:ok, pdf} <- CostInvoiceBasePdf.Ksef.render(xml) do
      send_download(conn, {:binary, pdf},
        filename: number <> ".pdf",
        content_type: "application/pdf",
        disposition: :inline
      )
    else
      _not_an_e_invoice -> refuse_file(conn)
    end
  end

  def e_invoice_pdf(conn, _params), do: refuse_file(conn)

  defp refuse_file(conn) do
    conn
    |> put_status(422)
    |> put_format(:html)
    |> render(:e_invoice,
      layout: false,
      error: "To nie jest e-faktura FA(3). Wybierz plik XML pobrany z KSeF, do 1 MB."
    )
  end

  defp render_pro_forma(conn, assigns), do: render(conn, :pro_forma, [layout: false, error: nil] ++ assigns)

  defp load_pro_forma(%{params: %{"token" => token}} = conn, _opts) do
    case GuestLinks.fetch(token) do
      {:ok, guest} ->
        document = guest |> GuestProForma.pro_forma() |> Document.from_pro_forma()
        assign(conn, guest: guest, document: document, token: token)

      :error ->
        conn |> put_status(404) |> render(:expired, layout: false) |> halt()
    end
  end

  defp prevent_indexing(conn, _opts), do: put_resp_header(conn, "x-robots-tag", "noindex, nofollow, noarchive")
end
