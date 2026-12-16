defmodule FirmowidWeb.Onboarding.Plugs.ClientAddress do
  @moduledoc """
  Copies the visitor's address into the session, for the LiveView of the sign-up flow, which
  cannot read request headers. The company look-up counts its requests per address.
  """
  @behaviour Plug

  import Plug.Conn

  alias FirmowidWeb.Infrastructure.Utilities.ClientIp

  @session_key "onboarding_client_ip"

  @doc "The session key under which the address reaches the LiveView."
  @spec session_key() :: String.t()
  def session_key, do: @session_key

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  @spec call(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def call(conn, _opts), do: put_session(conn, @session_key, ClientIp.forwarded(conn))
end
