defmodule FirmowidWeb.Organization.Controllers.Switch do
  @moduledoc """
  Switches the organization the user works in.

  The selected organization is stored in the session only after checking that the
  user has a usable member there. Other open tabs keep their organization until
  they load a page again: a LiveView reads the session when its socket connects.
  """
  use FirmowidWeb, :controller

  alias Firmowid.Core
  alias FirmowidWeb.Assistant.Utilities.Navigation, as: AssistantNavigation
  alias FirmowidWeb.Auth.Utilities.PendingAuthorization
  alias FirmowidWeb.Infrastructure.UserAuth
  alias FirmowidWeb.Invoicing.Utilities.Navigation, as: InvoicingNavigation
  alias FirmowidWeb.Organization.Utilities.Navigation, as: OrganizationNavigation

  @doc """
  Selects the organization given in the `organizacja` param. With `cel` set to
  the first steps, a just created organization continues with its setup.
  """
  @spec switch(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def switch(conn, %{"organizacja" => organization_id} = params) do
    with {:ok, conn, _organization} <- select(conn, organization_id) do
      redirect(conn,
        to: destination(conn, params["cel"], conn.assigns.current_user, organization_id)
      )
    end
  end

  @doc """
  Opens a sales invoice from a link in an e-mail, in the organization it belongs to: the person
  may work in another one now. With `asystent=ksef` the assistant opens instead, with a question
  about the invoice's submission to KSeF, when the organization's plan has it.
  """
  @spec open_sales_invoice(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def open_sales_invoice(conn, %{"organizacja" => organization_id, "id" => invoice_id} = params) do
    with {:ok, conn, organization} <- select(conn, organization_id) do
      path =
        if params["asystent"] == "ksef" and AssistantNavigation.available?(organization),
          do: AssistantNavigation.ksef_question_path(invoice_id),
          else: InvoicingNavigation.sales_invoice_show_path(invoice_id)

      redirect(conn, to: path)
    end
  end

  # Returns the answer to an organization the user cannot work in as a `Plug.Conn`.
  defp select(conn, organization_id) do
    user = conn.assigns.current_user

    case Enum.find(
           conn.assigns.organizations,
           &(&1.id == organization_id and Core.usable_organization?(user, &1))
         ) do
      nil ->
        conn
        |> LiveToast.put_toast(:error, gettext("You do not belong to this organization."))
        |> redirect(to: UserAuth.signed_in_path(conn))

      organization ->
        {:ok, put_session(conn, UserAuth.organization_session_key(), organization_id), organization}
    end
  end

  # A company that is ready right away goes back to the AI client waiting for it, if any.
  defp destination(conn, target, user, organization_id) do
    cond do
      target == OrganizationNavigation.first_steps_target() ->
        OrganizationNavigation.first_steps_path()

      path = PendingAuthorization.return_path(conn) ->
        path

      true ->
        UserAuth.signed_in_path_for_user(user, organization_id)
    end
  end
end
