defmodule FirmowidMcp.Guest.Gate do
  @moduledoc """
  Guards the MCP server for people without an account (`FirmowidMcp.Guest`): while the
  `:guest_tools_enabled` setting is off it answers as if the address did not exist, and it limits the
  requests. A batch is refused, because one request could then carry thousands of calls; the
  current MCP protocol has no batches.
  """
  @behaviour Plug

  import Plug.Conn

  alias FirmowidMcp.Guest.Limiter
  alias FirmowidWeb.Core.Router
  alias Phoenix.Router.NoRouteError

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    cond do
      not Application.fetch_env!(:firmowid, :guest_tools_enabled) ->
        raise NoRouteError, conn: conn, router: Router

      match?(%{"_json" => _batch}, conn.params) ->
        refuse(conn, 400, "Send one request at a time.")

      Limiter.allow?(conn) ->
        conn

      true ->
        refuse(conn, 429, "Too many requests. Try again in a minute.")
    end
  end

  defp refuse(conn, status, message) do
    conn |> put_resp_content_type("text/plain") |> send_resp(status, message) |> halt()
  end
end
