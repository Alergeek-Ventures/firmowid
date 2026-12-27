defmodule FirmowidWeb.Auth.Plugs.ProviderConnection do
  @moduledoc """
  Tells a provider account the account's holder connects with the button in the settings from a
  sign-in another site started.

  The provider's start address is a plain link, so any site can send a signed-in visitor there, and
  a browser signed in to a stranger's provider account would connect that one. The settings' button
  therefore posts a form, with its CSRF token, that marks the session. On the way back this plug
  hands the mark to the action, which connects nothing without it
  (`Firmowid.Core.User.Changes.ConnectToSignedInAccount`).
  """
  @behaviour Plug

  import Plug.Conn

  alias Firmowid.Core.IdentityProvider

  @key :connecting_provider
  # As long as a sign-in counts as recent, which connecting needs too.
  @lifetime 10 * 60

  @doc "Marks the session as connecting `provider`."
  @spec put(Plug.Conn.t(), IdentityProvider.t()) :: Plug.Conn.t()
  def put(conn, provider), do: put_session(conn, @key, %{provider: provider, at: now()})

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%{path_info: path_info} = conn, _opts) do
    # Decoded as the routes are matched, so that an encoded address counts too.
    case {conn.method, Enum.map(path_info, &URI.decode/1)} do
      {"GET", ["auth", "user", _provider]} ->
        leave(conn, get_session(conn, @key))

      {_method, ["auth", "user", _provider, "callback"]} ->
        come_back(conn, get_session(conn, @key))

      _other ->
        conn
    end
  end

  # The button's own redirect to the provider uses the mark up. A later visit, after a connection
  # given up at the provider, is not the button's.
  defp leave(conn, nil), do: conn
  defp leave(conn, %{left?: true}), do: delete_session(conn, @key)
  defp leave(conn, mark), do: put_session(conn, @key, Map.put(mark, :left?, true))

  defp come_back(conn, nil), do: conn

  defp come_back(conn, %{provider: provider, at: at}) do
    conn = delete_session(conn, @key)

    if now() - at <= @lifetime,
      do: Ash.PlugHelpers.set_context(conn, %{private: %{connecting_provider: provider}}),
      else: conn
  end

  defp now, do: System.system_time(:second)
end
