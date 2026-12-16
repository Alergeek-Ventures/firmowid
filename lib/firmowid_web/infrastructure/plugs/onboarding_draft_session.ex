defmodule FirmowidWeb.Infrastructure.Plugs.OnboardingDraftSession do
  @moduledoc """
  Gives a visitor of the sign-up flow the token of their onboarding draft (see
  `Firmowid.Core.OnboardingDraft`), before they have an account.

  The token lives in its own signed cookie, not in the Phoenix session: the session cookie
  ends with the browser, while a draft must survive it for 30 days. The cookie is HttpOnly,
  SameSite=Lax and, like the session cookie, Secure only in production (development and tests
  reach Phoenix over plain http); each visit renews it. A LiveView cannot read cookies, so the
  plug also copies the token into the session, where `FirmowidWeb.Infrastructure.Hooks.OnboardingDraft`
  finds it.

  ## Wiring

  Add it to the pipeline of the new onboarding routes, after `:fetch_session` (the `:browser`
  pipeline has it); the routes must also be `:browser`-piped, since the plug writes a cookie:

      pipeline :onboarding do
        plug FirmowidWeb.Infrastructure.Plugs.OnboardingDraftSession
      end

      scope "/", FirmowidWeb do
        pipe_through [:browser, :onboarding]
        ...
      end

  and add `FirmowidWeb.Infrastructure.Hooks.OnboardingDraft` to the `on_mount` of the live
  session of those routes.

  A cookie whose draft belongs to another account than the signed-in one is dropped for a new
  token, so a browser shared by two accounts never opens the first one's draft (signing out
  deletes the cookie, see `forget/1`).

  The plug only mints a token, which opens nothing until a draft is created with it. Only a
  visitor's first save creates the row, because a LiveView cannot set the cookie then.
  """

  @behaviour Plug

  import Plug.Conn

  alias Firmowid.Core
  alias Firmowid.Core.OnboardingDraft.Token

  @cookie "_firmowid_onboarding"
  @session_key "onboarding_draft_token"
  @max_age div(to_timeout(day: 30), 1000)
  @secure_cookies Application.compile_env(:firmowid, :environment) == :prod

  @doc "The session key under which the token reaches the LiveView."
  @spec session_key() :: String.t()
  def session_key, do: @session_key

  @doc "Deletes the visitor's cookie, so the next visit starts without a draft."
  @spec forget(Plug.Conn.t()) :: Plug.Conn.t()
  def forget(conn), do: delete_resp_cookie(conn, @cookie)

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  @spec call(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def call(conn, _opts) do
    conn = fetch_cookies(conn, signed: [@cookie])
    cookie = conn.cookies[@cookie]

    token =
      if cookie && !foreign_draft?(cookie, conn.assigns[:current_user]),
        do: cookie,
        else: Token.generate()

    conn
    |> put_resp_cookie(@cookie, token,
      sign: true,
      http_only: true,
      same_site: "Lax",
      secure: @secure_cookies,
      max_age: @max_age
    )
    |> put_session(@session_key, token)
  end

  defp foreign_draft?(token, %{id: user_id}) do
    match?(
      {:ok, %{user_id: other}} when not is_nil(other) and other != user_id,
      Core.get_onboarding_draft(token)
    )
  end

  defp foreign_draft?(_token, _anonymous), do: false
end
