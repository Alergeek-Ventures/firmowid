defmodule FirmowidWeb.Guest.Plugs.RequireEnabled do
  @moduledoc """
  Answers as if the address did not exist unless the tools for people without an account are on:
  the `:guest_tools_enabled` setting, off in production until they are published.
  """
  @behaviour Plug

  alias FirmowidWeb.Core.Router
  alias Phoenix.Router.NoRouteError

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    if Application.fetch_env!(:firmowid, :guest_tools_enabled),
      do: conn,
      else: raise(NoRouteError, conn: conn, router: Router)
  end
end
