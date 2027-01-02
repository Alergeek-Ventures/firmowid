defmodule FirmowidWeb.Settings.Controllers.NewsOptOut do
  @moduledoc """
  Turns the news email off for the holder of the link in it (`Firmowid.Guidance.News`), without a
  session: for a mail program that shows its own unsubscribe button and posts
  `List-Unsubscribe=One-Click` here (RFC 8058, which allows no redirect), and for the form of
  `FirmowidWeb.Settings.Views.NewsOptOut` in a browser without JavaScript. The token in the
  address is the permission, so no CSRF token is asked for.
  """
  use FirmowidWeb, :controller

  alias Firmowid.Guidance.News

  @doc "Turns the news email off for the account of the token."
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, %{"token" => token} = params) do
    case News.opt_out_user(token) do
      {:ok, user} ->
        News.set_enabled!(user, false)

        if params["List-Unsubscribe"],
          do: send_resp(conn, 200, ""),
          else: redirect(conn, to: ~p"/rezygnacja-z-nowosci/#{token}")

      :error ->
        send_resp(conn, 404, "")
    end
  end
end
