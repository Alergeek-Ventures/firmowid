defmodule FirmowidWeb.Auth.Plugs.PendingPassword do
  @moduledoc """
  The password a visitor chose for a new account, waiting for the code that proves the address.

  It lives only in the session of the browser it was typed in (an encrypted cookie), as a hash bound
  to the address, never in a link, a URL or a flash. A stranger who types somebody else's address
  therefore never gets their password onto the account: the owner of the mailbox who opens the
  button of the e-mail does so in a browser that holds none.

  Both sign-up screens use it, the sign-up flow's and the old one of a person connecting an AI
  client. As a plug of the code strategy's routes it:

    * hands the hash to the code sign-in, which gives it only to an account that very sign-in
      creates (`Firmowid.Core.User.Changes.SetPendingPassword`);
    * on a request for a new code to the same address, starts its lifetime anew, and on one for
      another address forgets it.

  Choosing the code instead, on the flow's screen of the address, forgets it, and every sign-in
  renews the session, which drops the password, used or not.
  """
  @behaviour Plug

  import Plug.Conn

  alias AshAuthentication.Argon2Provider

  @key :onboarding_password
  # As long as the code (the User `:otp` strategy's `otp_lifetime`); every new code starts it anew.
  @lifetime 15 * 60
  # How long a new code may still be asked for without typing the password again.
  @renewable_for 60 * 60
  @min_length 8

  @doc "Whether `password` is long enough for a new account."
  @spec long_enough?(String.t()) :: boolean()
  def long_enough?(password), do: String.length(password) >= @min_length

  @doc "Keeps `password`, hashed, for the account of `email`."
  @spec put(Plug.Conn.t(), String.t(), String.t()) :: Plug.Conn.t()
  def put(conn, email, password) do
    {:ok, hash} = Argon2Provider.hash(password)

    put_session(conn, @key, %{email: String.downcase(email), hash: hash, at: now()})
  end

  @doc "Starts the lifetime anew, for the new code that was sent."
  @spec renew(Plug.Conn.t()) :: Plug.Conn.t()
  def renew(conn), do: put_session(conn, @key, %{get_session(conn, @key) | at: now()})

  @doc "Forgets the password."
  @spec forget(Plug.Conn.t()) :: Plug.Conn.t()
  def forget(conn), do: delete_session(conn, @key)

  @doc """
  The address a password waits for, of the conn or of the session a LiveView is mounted with;
  `nil` when none does.
  """
  @spec email(Plug.Conn.t() | map()) :: String.t() | nil
  def email(%Plug.Conn{} = conn), do: waiting_for(get_session(conn, @key))
  def email(%{} = session), do: waiting_for(session[Atom.to_string(@key)])

  defp waiting_for(%{email: email, at: at}), do: if(now() - at <= @renewable_for, do: email)
  defp waiting_for(nil), do: nil

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%{method: "POST", path_info: ["auth", "user", "otp", "sign_in"]} = conn, _opts) do
    case get_session(conn, @key) do
      %{email: email, hash: hash, at: at} ->
        if now() - at <= @lifetime,
          do:
            Ash.PlugHelpers.set_context(conn, %{
              # Under `:private`, which an inspected changeset leaves out.
              private: %{pending_password: %{email: email, hashed_password: hash}}
            }),
          else: conn

      nil ->
        conn
    end
  end

  def call(%{method: "POST", path_info: ["auth", "user", "otp", "request"], params: params} = conn, _opts) do
    case {email(conn), params} do
      {nil, _params} ->
        delete_session(conn, @key)

      {pending, %{"user" => %{"email" => email}}} when is_binary(email) ->
        if String.downcase(String.trim(email)) == pending,
          do: renew(conn),
          else: delete_session(conn, @key)

      _no_address ->
        conn
    end
  end

  def call(conn, _opts), do: conn

  defp now, do: System.system_time(:second)
end
