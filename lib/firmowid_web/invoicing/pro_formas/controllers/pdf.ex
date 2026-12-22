defmodule FirmowidWeb.Invoicing.ProFormas.Controllers.Pdf do
  @moduledoc "Downloads a pro forma as a PDF."
  use FirmowidWeb, :controller

  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.Services.ProFormaPdf

  # sobelow_skip ["XSS.SendResp"]
  # The body is a generated PDF binary, served as an application/pdf attachment, not
  # user-provided HTML; the lookup is scoped to the authenticated actor.
  @doc "Sends the PDF of the pro forma with the given ID."
  def pdf(conn, %{"id" => id}) do
    scope = conn.assigns.ash_scope

    case Invoicing.get_pro_forma(id, scope: scope) do
      {:error, _not_found} ->
        send_resp(conn, 404, "Not found")

      {:ok, pro_forma} ->
        case ProFormaPdf.generate(pro_forma, conn.assigns.current_org, scope) do
          {:ok, pdf} ->
            send_download(conn, {:binary, pdf},
              filename: pro_forma.number <> ".pdf",
              content_type: "application/pdf"
            )

          {:error, _reason} ->
            send_resp(conn, 500, "PDF generation failed")
        end
    end
  end
end
