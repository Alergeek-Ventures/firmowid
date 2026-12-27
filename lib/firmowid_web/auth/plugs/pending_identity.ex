defmodule FirmowidWeb.Auth.Plugs.PendingIdentity do
  @moduledoc """
  A provider account (Facebook, for one) waiting for the code that proves its address.

  Like a pending password (`FirmowidWeb.Auth.Plugs.PendingPassword`) it lives only in the encrypted
  session of the browser that signed in with the provider. A stranger whose provider account carries
  somebody else's address therefore gains nothing: the owner of the mailbox who opens the e-mail
  does so in a browser that holds no provider account.

  As a plug of the code strategy's routes it hands the provider account to the code sign-in, which
  connects it only when the code was for the same address
  (`Firmowid.Core.User.Changes.ConnectProvenIdentity`). Every sign-in renews the session, which
  drops it, used or not. So does any other way of logging in begun instead: whoever asks for a code
  on the login page may be the next person at the same browser. Only the "new code" of the code's own
  screen, marked with `ponownie`, keeps it.
  """
  @behaviour Plug

  import Plug.Conn

  @key :pending_identity
  # Longer than one code lives (15 minutes), as the visitor may ask for a new one.
  @lifetime 60 * 60

  @doc "Keeps the provider account until a code proves `email`."
  @spec put(Plug.Conn.t(), atom(), String.t(), String.t()) :: Plug.Conn.t()
  def put(conn, provider, uid, email),
    do: put_session(conn, @key, %{provider: provider, uid: uid, email: email, at: now()})

  @doc "Forgets the provider account."
  @spec forget(Plug.Conn.t()) :: Plug.Conn.t()
  def forget(conn), do: delete_session(conn, @key)

  @doc "Whose account waits for a code to `email`, in the session a LiveView is mounted with; `nil` when none does."
  @spec provider(map(), String.t()) :: atom() | nil
  def provider(session, email) do
    case fresh(session[Atom.to_string(@key)]) do
      %{provider: provider, email: address} ->
        if String.downcase(address) == String.downcase(email), do: provider

      nil ->
        nil
    end
  end

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%{method: "POST", path_info: ["auth", "user", "otp", "sign_in"]} = conn, _opts) do
    case fresh(get_session(conn, @key)) do
      nil ->
        conn

      pending ->
        # A pending password may already be there.
        context = Ash.PlugHelpers.get_context(conn) || %{}
        private = Map.put(context[:private] || %{}, :pending_identity, Map.delete(pending, :at))
        Ash.PlugHelpers.set_context(conn, Map.put(context, :private, private))
    end
  end

  def call(%{method: "POST", path_info: ["auth", "user", "otp", "request"], params: params} = conn, _opts),
    do: if(params["ponownie"], do: conn, else: forget(conn))

  def call(conn, _opts), do: conn

  defp fresh(%{at: at} = pending), do: if(now() - at <= @lifetime, do: pending)
  defp fresh(nil), do: nil

  defp now, do: System.system_time(:second)
end
