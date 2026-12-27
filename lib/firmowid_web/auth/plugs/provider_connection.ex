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
  def call(%{path_info: ["auth", "user", _provider, "callback"]} = conn, _opts) do
    case get_session(conn, @key) do
      nil ->
        conn

      %{provider: provider, at: at} ->
        conn = delete_session(conn, @key)

        if now() - at <= @lifetime,
          do: Ash.PlugHelpers.set_context(conn, %{private: %{connecting_provider: provider}}),
          else: conn
    end
  end

  def call(conn, _opts), do: conn

  defp now, do: System.system_time(:second)
end
