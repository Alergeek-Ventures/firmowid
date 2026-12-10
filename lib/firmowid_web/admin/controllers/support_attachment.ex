defmodule FirmowidWeb.Admin.Controllers.SupportAttachment do
  @moduledoc """
  Opens a file a member added to a support request, for the team reading the ticket in
  PostHog. The note links here rather than to storage, so only a superuser signed in to
  Firmowid can open it, through a link that expires in minutes.
  """
  use FirmowidWeb, :controller

  alias Firmowid.Core.Services.SupportAttachments

  @doc "Redirects to a short-lived link to the attachment."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"organization_id" => organization_id, "id" => id, "filename" => filename}) do
    with {:ok, key} <- SupportAttachments.key_from(organization_id, id, filename),
         {:ok, url} <- SupportAttachments.presigned_url(key) do
      redirect(conn, external: url)
    else
      _invalid -> send_resp(conn, :not_found, "")
    end
  end
end
