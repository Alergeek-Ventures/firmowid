defmodule FirmowidWeb.Onboarding.Utilities.LoginIntent do
  @moduledoc """
  Marks a provider's login as begun on the account screen of the sign-up flow, so that one that fails
  comes back to that screen, with the reason, instead of to the ordinary login page.

  The mark lives in the signed session, set by the flow's own controller before the visitor leaves for
  the provider. It lasts 15 minutes and is gone with the session that a sign-in renews.
  """
  import Plug.Conn

  @key :onboarding_login
  @max_age 15 * 60

  @doc "Marks the visitor's next provider login as the account screen's."
  @spec put(Plug.Conn.t()) :: Plug.Conn.t()
  def put(conn), do: put_session(conn, @key, System.system_time(:second))

  @doc "Whether the visitor's session carries a fresh mark."
  @spec begun?(Plug.Conn.t()) :: boolean()
  def begun?(conn) do
    case get_session(conn, @key) do
      at when is_integer(at) -> System.system_time(:second) - at <= @max_age
      _none -> false
    end
  end

  @doc "Removes the mark, for a login that is not the account screen's."
  @spec delete(Plug.Conn.t()) :: Plug.Conn.t()
  def delete(conn), do: delete_session(conn, @key)
end
