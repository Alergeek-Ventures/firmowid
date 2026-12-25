defmodule FirmowidWeb.Guest.Utilities.KeptProForma do
  @moduledoc """
  The pro forma that waits in a cookie while its owner signs in or founds a company, so its content
  is neither in the session nor in the address they return to.
  """

  import Plug.Conn, only: [put_resp_cookie: 4, delete_resp_cookie: 3]

  alias FirmowidWeb.Auth.Utilities.PendingAuthorization
  alias FirmowidWeb.Core.Endpoint
  alias FirmowidWeb.Guest.Utilities.Navigation, as: GuestNavigation

  @cookie "_firmowid_pro_forma"
  # Only these pages read it, so no other request carries the document.
  @path "/pro-forma-bez-konta"
  @seconds 3600

  @doc "Keeps the pro forma of the link's token."
  @spec put(Plug.Conn.t(), String.t()) :: Plug.Conn.t()
  def put(conn, token) do
    put_resp_cookie(conn, @cookie, token,
      path: @path,
      max_age: @seconds,
      http_only: true,
      same_site: "Lax",
      secure: String.starts_with?(Endpoint.url(), "https://")
    )
  end

  @doc "The token of the kept pro forma."
  @spec token(Plug.Conn.t()) :: String.t() | nil
  def token(conn), do: conn.cookies[@cookie]

  @doc "Forgets the pro forma once it is saved."
  @spec delete(Plug.Conn.t()) :: Plug.Conn.t()
  def delete(conn), do: delete_resp_cookie(conn, @cookie, path: @path)

  @doc """
  Makes the setup of a company end at the kept pro forma. An AI client's request waits in the same
  place and goes first: its person can open the link of the pro forma again.
  """
  @spec return_after_setup(Plug.Conn.t()) :: Plug.Conn.t()
  def return_after_setup(conn) do
    with nil <- PendingAuthorization.client(conn),
         {:ok, _guest} <- GuestNavigation.fetch(token(conn)) do
      PendingAuthorization.put(conn, nil, GuestNavigation.save_path())
    else
      _client_or_error -> conn
    end
  end

  @doc "Ends what `return_after_setup/1` began."
  @spec stop_returning(Plug.Conn.t()) :: Plug.Conn.t()
  def stop_returning(conn) do
    if PendingAuthorization.return_path(conn) == GuestNavigation.save_path(),
      do: PendingAuthorization.delete(conn),
      else: conn
  end
end
