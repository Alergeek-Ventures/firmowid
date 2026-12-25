defmodule FirmowidWeb.Guest.Plugs.LimitCalls do
  @moduledoc """
  Limits the requests to the MCP server for people without an account. A batch is refused, because
  one request could then carry thousands of calls; the current MCP protocol has no batches.
  """
  @behaviour Plug

  import Plug.Conn

  alias FirmowidWeb.Guest.Utilities.Limiter

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%{body_params: %{"_json" => _batch}} = conn, _opts), do: refuse(conn, 400, "Send one request at a time.")

  def call(conn, _opts) do
    if Limiter.allow_call?(conn),
      do: conn,
      else: refuse(conn, 429, "Too many requests. Try again in a minute.")
  end

  defp refuse(conn, status, message) do
    conn |> put_resp_content_type("text/plain") |> send_resp(status, message) |> halt()
  end
end
