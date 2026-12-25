defmodule FirmowidWeb.Guest.Controllers.ProForma do
  @moduledoc """
  A pro forma made without an account (`FirmowidMcp.Guest`): its page and PDF, for anyone with the
  link, and saving it in an account.

  Saving signs the person in first, which may mean founding their company. Meanwhile the pro forma
  waits in a cookie (`FirmowidWeb.Guest.Utilities.KeptProForma`).
  """
  use FirmowidWeb, :controller

  alias Ash.Error.Forbidden
  alias Ash.Error.Invalid
  alias Firmowid.Core.Validations.ValidateIban
  alias Firmowid.Finances
  alias Firmowid.Invoicing
  alias Firmowid.Invoicing.ProFormaInvoice.Document
  alias Firmowid.Invoicing.Services.SalesInvoiceBasePdf
  alias Firmowid.Invoicing.Types.GuestProForma
  alias FirmowidWeb.Guest.Components.Pages
  alias FirmowidWeb.Guest.Utilities.KeptProForma
  alias FirmowidWeb.Guest.Utilities.Limiter
  alias FirmowidWeb.Guest.Utilities.Navigation, as: GuestNavigation
  alias FirmowidWeb.Invoicing.Utilities.Navigation

  plug :put_view, html: Pages
  plug :put_root_layout, html: false
  plug :keep_private
  plug :load_from_link when action in [:show, :pdf, :keep]
  plug :stop_returning when action in [:confirm, :save]
  plug :load_kept when action in [:confirm, :save]

  @doc "The page of a pro forma."
  def show(conn, _params), do: render_page(conn)

  # sobelow_skip ["XSS.SendResp"]
  # The body is a generated PDF binary, served as an application/pdf attachment.
  @doc "The PDF of a pro forma."
  def pdf(conn, _params) do
    %{guest: guest, document: document} = conn.assigns

    if Limiter.allow_pdf?(conn) do
      {:ok, pdf} =
        SalesInvoiceBasePdf.render(document,
          show_vat: guest.seller_is_vat_payer,
          firmowid_branding: true
        )

      send_download(conn, {:binary, pdf},
        filename: guest.number <> ".pdf",
        content_type: "application/pdf"
      )
    else
      conn |> put_status(429) |> render_page(error: Pages.too_many_pdfs())
    end
  end

  @doc "Keeps the pro forma of the link while the person signs in."
  def keep(conn, %{"token" => token}), do: conn |> KeptProForma.put(token) |> redirect(to: GuestNavigation.save_path())

  @doc "Asks the signed-in member whether to save the pro forma in their company."
  def confirm(conn, _params), do: render_page(conn)

  @doc "Saves the pro forma in the company whose NIP it states."
  def save(conn, _params) do
    %{guest: guest, document: document, current_org: organization, ash_scope: scope} =
      conn.assigns

    with nil <- obstacle(guest, organization),
         {:ok, pro_forma} <-
           document |> Document.attributes() |> Invoicing.issue_pro_forma(scope: scope) do
      conn |> KeptProForma.delete() |> redirect(to: Navigation.pro_forma_show_path(pro_forma))
    else
      obstacle when is_atom(obstacle) ->
        render_page(conn)

      {:error, %Forbidden{}} ->
        render_page(conn, error: Pages.not_permitted(organization))

      {:error, %Invalid{errors: [%{field: :number} | _]}} ->
        render_page(conn, error: Pages.number_in_use())
    end
  end

  defp render_page(conn, assigns \\ []) do
    organization = conn.assigns[:current_org]

    render(
      conn,
      :pro_forma,
      Keyword.merge(
        [
          layout: false,
          error: nil,
          organization: organization,
          obstacle: organization && obstacle(conn.assigns.guest, organization),
          unknown_account?: organization && unknown_account?(conn.assigns)
        ],
        assigns
      )
    )
  end

  defp obstacle(guest, organization) do
    cond do
      guest.seller_nip != organization.nip -> :other_company
      guest.seller_is_vat_payer != organization.is_vat_payer -> :other_vat_status
      true -> nil
    end
  end

  # Anyone can state this company's NIP with an account of their own, and the client pays to that account.
  defp unknown_account?(%{guest: guest, ash_scope: scope}) do
    Enum.all?(
      Finances.list_bank_accounts!(scope: scope),
      &(ValidateIban.with_polish_prefix(&1.iban) != guest.seller_account_number)
    )
  end

  defp load_from_link(%{params: %{"token" => token}} = conn, _opts) do
    # The address holds the document, so no page opened from here may learn it.
    conn |> put_resp_header("referrer-policy", "no-referrer") |> load(token)
  end

  defp stop_returning(conn, _opts), do: KeptProForma.stop_returning(conn)

  defp load_kept(conn, _opts), do: load(conn, KeptProForma.token(conn))

  defp load(conn, token) do
    case GuestNavigation.fetch(token) do
      {:ok, guest} ->
        document = guest |> GuestProForma.pro_forma() |> Document.from_pro_forma()
        assign(conn, guest: guest, document: document, token: token)

      :error ->
        conn |> put_status(404) |> render(:no_pro_forma, layout: false) |> halt()
    end
  end

  defp keep_private(conn, _opts) do
    conn
    |> put_resp_header("x-robots-tag", "noindex, nofollow, noarchive")
    |> put_resp_header("cache-control", "private, no-store")
  end
end
